// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Darwin
import Foundation

public struct DiscoveredBridgeHost: Identifiable, Equatable, Sendable {
    public let id: String
    public let hostName: String
    public let baseURL: URL
    public let pairingOpen: Bool

    public init(id: String, hostName: String, baseURL: URL, pairingOpen: Bool) {
        self.id = id
        self.hostName = hostName
        self.baseURL = baseURL
        self.pairingOpen = pairingOpen
    }
}

private struct DiscoveryReplyPayload: Decodable {
    let service: String?
    let host_name: String?
    let port: Int?
    let urls: [String]?
    let pairing_open: Bool?
}

@MainActor
public final class BridgeDiscoveryService: ObservableObject {
    @Published public private(set) var hosts: [DiscoveredBridgeHost] = []
    @Published public private(set) var isScanning: Bool = false

    private var scanTask: Task<Void, Never>?
    private let discoveryPort: UInt16

    public init(discoveryPort: UInt16 = 18493) {
        self.discoveryPort = discoveryPort
    }

    public func startScanning() {
        stopScanning()
        hosts = []
        isScanning = true
        let port = discoveryPort

        scanTask = Task { [weak self] in
            await Self.performDiscoveryLoop(port: port) { found in
                guard let self, !Task.isCancelled else { return }
                await MainActor.run {
                    self.mergeDiscovered(found)
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.isScanning = false
        }
    }

    public func stopScanning() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    private func mergeDiscovered(_ incoming: DiscoveredBridgeHost) {
        if let idx = hosts.firstIndex(where: { $0.id == incoming.id }) {
            hosts[idx] = incoming
        } else {
            hosts.append(incoming)
        }
    }

    private nonisolated static func performDiscoveryLoop(
        port: UInt16,
        onFound: @Sendable @escaping (DiscoveredBridgeHost) async -> Void
    ) async {
        await Task.detached(priority: .utility) {
            let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            defer { Darwin.close(sock) }

            var broadcastEnable: Int32 = 1
            Darwin.setsockopt(
                sock,
                SOL_SOCKET,
                SO_BROADCAST,
                &broadcastEnable,
                socklen_t(MemoryLayout<Int32>.size)
            )

            var timeout = timeval(tv_sec: 0, tv_usec: 400_000)
            Darwin.setsockopt(
                sock,
                SOL_SOCKET,
                SO_RCVTIMEO,
                &timeout,
                socklen_t(MemoryLayout<timeval>.size)
            )

            let targets = broadcastTargets()
            let magicBytes = Array("LAYLOC_DISCOVER".utf8)

            for round in 0..<6 {
                if Task.isCancelled { return }
                for targetIP in targets {
                    sendProbe(sock: sock, ip: targetIP, port: port, bytes: magicBytes)
                }

                let deadline = Date().addingTimeInterval(1.1)
                while Date() < deadline {
                    if Task.isCancelled { return }
                    if let host = receiveReply(sock: sock, defaultPort: Int(port - 1)) {
                        await onFound(host)
                    }
                }

                if round < 5 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }.value
    }

    private nonisolated static func sendProbe(sock: Int32, ip: String, port: UInt16, bytes: [UInt8]) {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard Darwin.inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return }

        bytes.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    _ = Darwin.sendto(
                        sock,
                        base,
                        rawBuf.count,
                        0,
                        saPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
    }

    private nonisolated static func receiveReply(sock: Int32, defaultPort: Int) -> DiscoveredBridgeHost? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        var senderStorage = sockaddr_storage()
        var senderLen = socklen_t(MemoryLayout<sockaddr_storage>.size)

        let bytesRead = withUnsafeMutablePointer(to: &senderStorage) { storagePtr in
            storagePtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.recvfrom(sock, &buffer, buffer.count, 0, saPtr, &senderLen)
            }
        }
        guard bytesRead > 0 else { return nil }

        guard senderStorage.ss_family == sa_family_t(AF_INET) else { return nil }
        var senderIP = ""
        withUnsafePointer(to: &senderStorage) { storagePtr in
            storagePtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { inPtr in
                var addrCopy = inPtr.pointee.sin_addr
                var cString = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if Darwin.inet_ntop(AF_INET, &addrCopy, &cString, socklen_t(INET_ADDRSTRLEN)) != nil {
                    senderIP = String(cString: cString)
                }
            }
        }
        guard !senderIP.isEmpty else { return nil }

        let data = Data(buffer.prefix(bytesRead))
        guard let payload = try? JSONDecoder().decode(DiscoveryReplyPayload.self, from: data),
              payload.service == "LayLocBridge" else {
            return nil
        }

        let httpPort = payload.port ?? defaultPort
        guard let baseURL = URL(string: "http://\(senderIP):\(httpPort)"),
              PrivacyGuard.isAuthorizedBridgeURL(baseURL) else {
            return nil
        }

        let hostName = payload.host_name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (hostName?.isEmpty == false) ? hostName! : senderIP
        return DiscoveredBridgeHost(
            id: baseURL.absoluteString,
            hostName: displayName,
            baseURL: baseURL,
            pairingOpen: payload.pairing_open ?? false
        )
    }

    private nonisolated static func broadcastTargets() -> [String] {
        var targets: [String] = []
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        if Darwin.getifaddrs(&ifaddrsPtr) == 0, let first = ifaddrsPtr {
            defer { Darwin.freeifaddrs(first) }
            var current: UnsafeMutablePointer<ifaddrs>? = first
            while let ptr = current {
                let ifa = ptr.pointee
                let flags = Int32(ifa.ifa_flags)
                let isUp = (flags & IFF_UP) != 0
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                let supportsBroadcast = (flags & IFF_BROADCAST) != 0

                if isUp && !isLoopback && supportsBroadcast,
                   let addr = ifa.ifa_addr,
                   addr.pointee.sa_family == sa_family_t(AF_INET),
                   let dstAddr = ifa.ifa_dstaddr,
                   dstAddr.pointee.sa_family == sa_family_t(AF_INET) {
                    var inAddr = dstAddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        $0.pointee.sin_addr
                    }
                    var cString = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if Darwin.inet_ntop(AF_INET, &inAddr, &cString, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: cString)
                        if !ip.isEmpty && !targets.contains(ip) {
                            targets.append(ip)
                        }
                    }
                }
                current = ifa.ifa_next
            }
        }
        if !targets.contains("255.255.255.255") {
            targets.append("255.255.255.255")
        }
        return targets
    }
}
