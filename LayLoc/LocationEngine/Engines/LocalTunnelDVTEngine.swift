// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation
#if canImport(LayLocDeviceTunnel)
import LayLocDeviceTunnel
#endif

public struct PairingValidationResult: Sendable {
    public let ok: Bool
    public let udid: String?
    public let error: String?
    public let mode: String?
    public let identifier: String?

    public init(
        ok: Bool,
        udid: String?,
        error: String?,
        mode: String? = nil,
        identifier: String? = nil
    ) {
        self.ok = ok
        self.udid = udid
        self.error = error
        self.mode = mode
        self.identifier = identifier
    }
}

private struct RustTunnelResponse: Decodable {
    let ok: Bool
    let mode: String?
    let code: String?
    let error: String?
    let detail: String?
    let udid: String?
    let identifier: String?
}

private final class RemotePairingBonjourResolver: NSObject, NetServiceBrowserDelegate, NetServiceDelegate, @unchecked Sendable {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var discoveredPorts: [Int] = []
    private var continuation: CheckedContinuation<[Int], Never>?
    private var retainSelf: RemotePairingBonjourResolver?
    private var finished = false

    static func discoverPorts(timeoutSeconds: TimeInterval = 0.9) async -> [Int] {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let resolver = RemotePairingBonjourResolver(continuation: continuation)
                resolver.start(timeoutSeconds: timeoutSeconds)
            }
        }
    }

    private init(continuation: CheckedContinuation<[Int], Never>) {
        self.continuation = continuation
        super.init()
    }

    private func start(timeoutSeconds: TimeInterval) {
        retainSelf = self
        browser.delegate = self
        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
            self.finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser.stop()
        browser.delegate = nil
        for svc in services {
            svc.stop()
            svc.delegate = nil
        }
        services.removeAll()
        let result = discoveredPorts
        let cont = continuation
        continuation = nil
        retainSelf = nil
        cont?.resume(returning: result)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !finished else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 0.7)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        finish()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard !finished else { return }
        if sender.port > 0, !discoveredPorts.contains(sender.port) {
            discoveredPorts.append(sender.port)
        }
    }
}

@MainActor
public final class LocalTunnelDVTEngine: LocationSimulationEngine {
    public let kind: EngineKind = .localTunnelDVT
    public let displayName = "LocalDevVPN (No PC)"
    public let capabilities = EngineCapabilities(
        isSystemWide: true,
        requiresCompanionHost: false,
        requiresMFiCredentials: false,
        requiresPhysicalAccessory: false,
        reportedSourceLabel: "isSimulatedBySoftware = true (On-Device LocalDevVPN DVT)",
        summaryKey: "engine.local_tunnel.summary",
        limitationsKey: "engine.local_tunnel.limitations"
    )

    public private(set) var state: EngineRunState = .idle {
        didSet { onStateChange?(state) }
    }
    public private(set) var communicationStatus: String = "Idle"
    public var onStateChange: ((EngineRunState) -> Void)?
    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    public var tunnelHostIP: String = "10.7.0.1"
    public var pairingRecordData: Data?

    private static let transientRetryCodes: Set<String> = ["VPN_OFF", "TIMEOUT", "RSD_FAILED", "DVT_FAILED"]

    public init() {}

    nonisolated public static var isNativeTunnelLinked: Bool {
        #if canImport(LayLocDeviceTunnel)
        return true
        #else
        return false
        #endif
    }

    nonisolated public static func validatePairingRecord(_ data: Data) -> PairingValidationResult {
        guard !data.isEmpty else {
            return PairingValidationResult(ok: false, udid: nil, error: "Empty pairing file.")
        }
        #if canImport(LayLocDeviceTunnel)
        let jsonStr: String = data.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                return "{\"ok\":false,\"error\":\"Empty pairing buffer\"}"
            }
            guard let cPtr = layloc_tunnel_validate_pairing(ptr, data.count) else {
                return "{\"ok\":false,\"error\":\"Null response from native tunnel\"}"
            }
            defer { layloc_tunnel_free_string(cPtr) }
            return String(cString: cPtr)
        }
        if let decoded = Self.decodeResponse(jsonStr) {
            return PairingValidationResult(
                ok: decoded.ok,
                udid: decoded.udid,
                error: decoded.error,
                mode: decoded.mode,
                identifier: decoded.identifier
            )
        }
        return PairingValidationResult(ok: false, udid: nil, error: "Failed to parse validation response.")
        #else
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            let hasLockdown = plist["HostCertificate"] != nil || plist["DeviceCertificate"] != nil || plist["HostID"] != nil
            let hasRP = plist["public_key"] != nil && plist["private_key"] != nil && plist["identifier"] != nil
            if hasLockdown || hasRP {
                let udid = plist["UDID"] as? String
                let identifier = plist["identifier"] as? String
                let mode = (hasRP && hasLockdown) ? "dual" : (hasRP ? "remote_pairing" : "lockdown")
                return PairingValidationResult(ok: true, udid: udid, error: nil, mode: mode, identifier: identifier)
            }
        }
        return PairingValidationResult(ok: false, udid: nil, error: "Invalid mobiledevicepairing / rppairing plist format.")
        #endif
    }

    public func start(target: SimulatedTargetLocation) async throws {
        state = .starting
        try await pushCoordinate(target, isStart: true)
    }

    public func update(target: SimulatedTargetLocation) async throws {
        try await pushCoordinate(target, isStart: false)
    }

    public func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async {
        state = .stopping
        #if canImport(LayLocDeviceTunnel)
        _ = await Self.callNativeStop()
        #endif
        communicationStatus = "Disconnected"
        state = .idle
        onLog?(.info, "LocalTunnel", "Stopped on-device LocalDevVPN simulation and restored real GPS.")
    }

    public func runSelfTest() async -> EngineSelfTestReport {
        var checks: [String] = []
        checks.append("Native Rust tunnel linked: \(Self.isNativeTunnelLinked)")

        guard let pairingData = pairingRecordData, !pairingData.isEmpty else {
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: L10n.tr("pair.local.error.no_file"),
                checks: checks + ["Pairing file: missing"]
            )
        }

        let validation = Self.validatePairingRecord(pairingData)
        guard validation.ok else {
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: validation.error ?? L10n.tr("pair.local.error.invalid_file"),
                checks: checks + ["Pairing file invalid: \(validation.error ?? "unknown")"]
            )
        }
        checks.append("Pairing file valid (UDID=\(validation.udid ?? "present"))")

        #if canImport(LayLocDeviceTunnel)
        let host = await Self.effectiveHostTarget(baseHostIP: tunnelHostIP, pairingData: pairingData)
        let rawJson = await Self.callNativeProbe(hostIP: host, pairingData: pairingData)
        guard let res = Self.decodeResponse(rawJson) else {
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: "Invalid native tunnel response.",
                checks: checks
            )
        }
        if res.ok {
            let msg = res.detail ?? "LocalDevVPN tunnel ready (\(res.mode ?? "dvt"))."
            communicationStatus = msg
            return EngineSelfTestReport(
                engineKind: kind,
                passed: true,
                summary: msg,
                checks: checks + [msg]
            )
        } else {
            let msg = res.error ?? "Tunnel probe failed."
            communicationStatus = msg
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: msg,
                checks: checks + ["Probe failed (\(res.code ?? "ERR")): \(msg)"]
            )
        }
        #else
        return EngineSelfTestReport(
            engineKind: kind,
            passed: false,
            summary: "LayLocDeviceTunnel.xcframework is not linked in this build.",
            checks: checks
        )
        #endif
    }

    private func pushCoordinate(_ target: SimulatedTargetLocation, isStart: Bool) async throws {
        guard let pairingData = pairingRecordData, !pairingData.isEmpty else {
            let err = DiagnosticErrorCatalog.localTunnelMissingPairing()
            state = .failed(err)
            throw EngineFailure.structured(err)
        }

        #if canImport(LayLocDeviceTunnel)
        let host = await Self.effectiveHostTarget(baseHostIP: tunnelHostIP, pairingData: pairingData)
        let rawJson = await Self.callNativeStartOrUpdate(
            hostIP: host,
            pairingData: pairingData,
            latitude: target.latitude,
            longitude: target.longitude
        )
        guard let res = Self.decodeResponse(rawJson) else {
            let err = DiagnosticErrorCatalog.localTunnelFailed(detail: "Corrupted response from native tunnel.")
            state = .failed(err)
            throw EngineFailure.structured(err)
        }
        if res.ok {
            communicationStatus = "LocalDevVPN (\(host)) | mode=\(res.mode ?? "dvt")"
            state = .active
            if isStart {
                onLog?(.info, "LocalTunnel", "On-device LocalDevVPN simulation started (\(communicationStatus)).")
            }
            return
        }

        var finalRes = res
        if !isStart, Self.transientRetryCodes.contains((res.code ?? "").uppercased()) {
            state = .reconnecting(attempt: 1)
            communicationStatus = "Reconnecting..."
            onLog?(.warning, "LocalTunnel", "Transient tunnel drop (\(res.code ?? "ERR")); attempting automatic reconnect...")
            try? await Task.sleep(nanoseconds: 400_000_000)

            let retryHost = await Self.effectiveHostTarget(baseHostIP: tunnelHostIP, pairingData: pairingData)
            let retryJson = await Self.callNativeStartOrUpdate(
                hostIP: retryHost,
                pairingData: pairingData,
                latitude: target.latitude,
                longitude: target.longitude
            )
            if let decodedRetry = Self.decodeResponse(retryJson) {
                if decodedRetry.ok {
                    communicationStatus = "LocalDevVPN (\(retryHost)) | mode=\(decodedRetry.mode ?? "dvt")"
                    state = .active
                    onLog?(.info, "LocalTunnel", "Reconnected on-device LocalDevVPN tunnel (\(communicationStatus)).")
                    return
                }
                finalRes = decodedRetry
            }
        }

        let detail = finalRes.error ?? "Native tunnel failed (\(finalRes.code ?? "UNKNOWN"))."
        let err = DiagnosticErrorCatalog.localTunnelError(code: finalRes.code, detail: detail)
        communicationStatus = "Error: \(detail)"
        state = .failed(err)
        onLog?(.error, "LocalTunnel", detail)
        throw EngineFailure.structured(err)
        #else
        let err = DiagnosticErrorCatalog.localTunnelFailed(detail: "LayLocDeviceTunnel.xcframework not linked.")
        state = .failed(err)
        throw EngineFailure.structured(err)
        #endif
    }

    public func refreshConnectionIfNeeded(target: SimulatedTargetLocation) async {
        guard state == .active, pairingRecordData != nil else { return }
        try? await pushCoordinate(target, isStart: false)
    }

    internal nonisolated static func effectiveHostTarget(baseHostIP: String, pairingData: Data) async -> String {
        let clean = baseHostIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "10.7.0.1" : clean
        if base.contains(":") {
            return base
        }
        let validation = validatePairingRecord(pairingData)
        guard validation.mode == "remote_pairing" || validation.mode == "dual" else {
            return base
        }
        let discovered = await RemotePairingBonjourResolver.discoverPorts(timeoutSeconds: 0.9)
        var ports: [Int] = [49152]
        for p in discovered where p > 0 && !ports.contains(p) {
            ports.append(p)
        }
        if ports.count == 1 {
            return base
        }
        return "\(base):\(ports.map(String.init).joined(separator: ","))"
    }

    private nonisolated static func decodeResponse(_ json: String) -> RustTunnelResponse? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RustTunnelResponse.self, from: data)
    }

    #if canImport(LayLocDeviceTunnel)
    private nonisolated static func callNativeProbe(hostIP: String, pairingData: Data) async -> String {
        await Task.detached(priority: .userInitiated) {
            hostIP.withCString { hostPtr in
                pairingData.withUnsafeBytes { rawBuf in
                    guard let bytePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                        return "{\"ok\":false,\"error\":\"Empty pairing buffer\"}"
                    }
                    guard let cPtr = layloc_tunnel_probe(hostPtr, bytePtr, pairingData.count) else {
                        return "{\"ok\":false,\"error\":\"Null response from native tunnel\"}"
                    }
                    defer { layloc_tunnel_free_string(cPtr) }
                    return String(cString: cPtr)
                }
            }
        }.value
    }

    private nonisolated static func callNativeStartOrUpdate(
        hostIP: String,
        pairingData: Data,
        latitude: Double,
        longitude: Double
    ) async -> String {
        await Task.detached(priority: .userInitiated) {
            hostIP.withCString { hostPtr in
                pairingData.withUnsafeBytes { rawBuf in
                    guard let bytePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                        return "{\"ok\":false,\"error\":\"Empty pairing buffer\"}"
                    }
                    guard let cPtr = layloc_tunnel_start_or_update(
                        hostPtr,
                        bytePtr,
                        pairingData.count,
                        latitude,
                        longitude
                    ) else {
                        return "{\"ok\":false,\"error\":\"Null response from native tunnel\"}"
                    }
                    defer { layloc_tunnel_free_string(cPtr) }
                    return String(cString: cPtr)
                }
            }
        }.value
    }

    private nonisolated static func callNativeStop() async -> String {
        await Task.detached(priority: .userInitiated) {
            guard let cPtr = layloc_tunnel_stop_and_clear() else {
                return "{\"ok\":true}"
            }
            defer { layloc_tunnel_free_string(cPtr) }
            return String(cString: cPtr)
        }.value
    }
    #endif
}
