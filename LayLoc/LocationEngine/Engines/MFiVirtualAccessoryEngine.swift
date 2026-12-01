// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

import Foundation

private final class ThreadSafeTargetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: SimulatedTargetLocation

    init(_ initial: SimulatedTargetLocation) {
        self.value = initial
    }

    func get() -> SimulatedTargetLocation {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ next: SimulatedTargetLocation) {
        lock.lock()
        value = next
        lock.unlock()
    }
}

/// CoreAccessories + iAP2 + MFi-v3 + NMEA-0183 virtual accessory engine.
/// Strictly requires user-imported authorized Apple MFi-v3 credentials in Keychain.
@MainActor
public final class MFiVirtualAccessoryEngine: LocationSimulationEngine {
    public let kind: EngineKind = .mfiVirtualAccessory
    public let displayName = "MFi Virtual Accessory (iAP2 / NMEA)"
    public let capabilities = EngineCapabilities(
        isSystemWide: true,
        requiresCompanionHost: false,
        requiresMFiCredentials: true,
        requiresPhysicalAccessory: false,
        reportedSourceLabel: "isProducedByAccessory = true (iAP2 / MFi-v3)",
        summaryKey: "engine.mfi_virtual.summary",
        limitationsKey: "engine.mfi_virtual.limitations"
    )

    public private(set) var state: EngineRunState = .idle {
        didSet { onStateChange?(state) }
    }
    public private(set) var communicationStatus: String = "Idle"
    public var onStateChange: ((EngineRunState) -> Void)?
    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    private let credentialProvider: MFiCredentialProvider
    private var transport: LLVirtualAccessoryTransport?
    private var link: IAP2LinkSession?
    private var streamTask: Task<Void, Never>?
    private nonisolated let targetBox = ThreadSafeTargetBox(SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737))

    public init(credentialProvider: MFiCredentialProvider) {
        self.credentialProvider = credentialProvider
    }

    public func start(target: SimulatedTargetLocation) async throws {
        state = .starting
        setLiveTarget(target)

        let signer: LLMFiSigner
        do {
            guard let loaded = try credentialProvider.loadSigner() else {
                let err = DiagnosticErrorCatalog.missingMFiCredentials()
                state = .failed(err)
                communicationStatus = "Missing MFi Credentials"
                onLog?(.error, "MFiEngine", err.detail)
                throw EngineFailure.structured(err)
            }
            signer = loaded
        } catch let failure as EngineFailure {
            throw failure
        } catch {
            let err = DiagnosticErrorCatalog.missingMFiCredentials()
            state = .failed(err)
            throw EngineFailure.structured(err)
        }

        let createdTransport: LLVirtualAccessoryTransport
        do {
            createdTransport = try LLVirtualAccessoryTransport(eventHandler: { [weak self] event, fields in
                Task { @MainActor in
                    self?.onLog?(.debug, "CoreAccessories", "\(event): \(fields)")
                }
            })
        } catch {
            let err = DiagnosticErrorCatalog.virtualTransportUnavailable(detail: error.localizedDescription)
            state = .failed(err)
            communicationStatus = "Transport Unavailable"
            onLog?(.error, "MFiEngine", err.detail)
            throw EngineFailure.structured(err)
        }

        self.transport = createdTransport
        let linkSession = IAP2LinkSession(
            stream: createdTransport.socket,
            shouldCancel: { Task.isCancelled },
            emit: { [weak self] event, fields in
                Task { @MainActor in
                    self?.onLog?(.debug, "iAP2", "\(event): \(fields)")
                }
            }
        )
        self.link = linkSession
        self.communicationStatus = "iAP2 Endpoint Published"

        streamTask = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runSessionLoop(link: linkSession, signer: signer)
        }
        state = .active
    }

    public func update(target: SimulatedTargetLocation) async throws {
        setLiveTarget(target)
        transport?.socket.nudge()
    }

    public func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async {
        state = .stopping
        streamTask?.cancel()
        streamTask = nil

        if let link {
            let loc = fallbackRealLocation ?? getLiveTarget()
            if let degraded = try? NMEA0183Generator.locationSentences(for: loc, hdop: 35.0, fixQuality: 1, satellites: 4),
               let degMsg = try? NMEA0183Generator.locationMessage(sentences: [degraded[1], degraded[2]].compactMap { $0 }) {
                link.sendBestEffort(degMsg, timeout: 0.2)
            }
            let voidMap = NMEA0183Generator.voidLocationSentences()
            if let voidMsg = try? NMEA0183Generator.locationMessage(sentences: [voidMap[1], voidMap[2]].compactMap { $0 }) {
                link.sendBestEffort(voidMsg, timeout: 0.2)
            }
            link.sendReset()
            link.close()
        }
        link = nil
        transport?.close()
        transport = nil
        communicationStatus = "Disconnected"
        state = .idle
        onLog?(.info, "MFiEngine", "Sent degraded + void NMEA & iAP2 RST; detached virtual accessory.")
    }

    public func runSelfTest() async -> EngineSelfTestReport {
        var checks: [String] = []
        let pkt = LLIAP2Packet(flags: LLIAP2LinkFlags.ACK.rawValue, sequence: 1, acknowledgement: 0, session: 1, payload: Data([0x40, 0x40, 0x00, 0x06, 0xAA, 0x00]))
        let raw = pkt.encode()
        let decoded = try? LLIAP2Packet.decode(from: raw)
        let wireOK = decoded?.sequence == 1 && decoded?.session == 1
        checks.append("iAP2 Packet Wire Checksum Roundtrip: \(wireOK ? "OK" : "FAIL")")

        let nmea = try? NMEA0183Generator.locationSentences(for: SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737))
        let nmeaOK = (nmea?[1].flatMap { NMEA0183Generator.verifyChecksum($0) ? $0 : nil } != nil)
            && (nmea?[2].flatMap { NMEA0183Generator.verifyChecksum($0) ? $0 : nil } != nil)
        checks.append("NMEA-0183 GPGGA/GPRMC XOR Checksum: \(nmeaOK ? "OK" : "FAIL")")

        let hasCreds = credentialProvider.currentMetadata() != nil
        checks.append("Authorized MFi-v3 Credentials in Keychain: \(hasCreds ? "Present" : "Missing (required for live injection)")")

        return EngineSelfTestReport(
            engineKind: kind,
            passed: wireOK && nmeaOK && hasCreds,
            summary: hasCreds ? "Protocol & credentials ready." : "Wire/NMEA OK; authorized MFi credentials not imported.",
            checks: checks
        )
    }

    private nonisolated func setLiveTarget(_ target: SimulatedTargetLocation) {
        targetBox.set(target)
    }

    private nonisolated func getLiveTarget() -> SimulatedTargetLocation {
        targetBox.get()
    }

    private nonisolated func runSessionLoop(link: IAP2LinkSession, signer: LLMFiSigner) async {
        do {
            try link.handshake()
            await MainActor.run { self.communicationStatus = "iAP2 Link Ready (Handshaked)" }

            var identified = false
            var authenticated = false
            var activeSentences = Set<UInt16>()

            while !Task.isCancelled {
                if let msg = try link.receive(timeout: 0.4) {
                    let params = try LLIAP2Parameter.parseParameters(from: msg.body)
                    switch msg.identifier {
                    case 0xAA00:
                        let body = LLIAP2Parameter.encode(0, data: signer.certificateContainerData)
                        try link.send(LLIAP2Message(identifier: 0xAA01, body: body))
                    case 0xAA02:
                        guard let chal = params.first(where: { $0.identifier == 0 })?.data else {
                            throw IAP2LinkError.protocolError("Missing MFi challenge parameter")
                        }
                        let sig = try signer.signChallenge(chal)
                        let body = LLIAP2Parameter.encode(0, data: sig)
                        try link.send(LLIAP2Message(identifier: 0xAA03, body: body))
                    case 0xAA05:
                        authenticated = true
                        await MainActor.run { self.communicationStatus = "MFi-v3 Authenticated (0xAA05)" }
                    case 0xAA04:
                        await MainActor.run {
                            let err = DiagnosticErrorCatalog.mfiAuthRejected()
                            self.state = .failed(err)
                            self.communicationStatus = "Authentication Failed (0xAA04)"
                        }
                        return
                    case 0x1D00:
                        let idMsg = try NMEA0183Generator.identificationMessage()
                        try link.send(idMsg)
                    case 0x1D02:
                        identified = true
                        await MainActor.run { self.communicationStatus = "Accessory Identified (0x1D02)" }
                    case 0xFFFA:
                        activeSentences = Set(params.filter { ($0.identifier == 1 || $0.identifier == 2) && $0.data.isEmpty }.map(\.identifier))
                        await MainActor.run { self.communicationStatus = "Streaming NMEA (0xFFFA)" }
                    case 0xFFFC:
                        activeSentences.removeAll()
                        await MainActor.run { self.communicationStatus = "Location Unsubscribed (0xFFFC)" }
                    default:
                        break
                    }
                }

                if authenticated && identified && !activeSentences.isEmpty && !Task.isCancelled {
                    let target = getLiveTarget()
                    let sentences = try NMEA0183Generator.locationSentences(for: target)
                    let outgoing = activeSentences.sorted().compactMap { sentences[$0] }
                    if !outgoing.isEmpty {
                        let msg = try NMEA0183Generator.locationMessage(sentences: outgoing)
                        try link.send(msg)
                    }
                }
            }
        } catch {
            if !Task.isCancelled {
                await MainActor.run {
                    let err = DiagnosticErrorCatalog.virtualTransportUnavailable(detail: error.localizedDescription)
                    self.state = .failed(err)
                    self.communicationStatus = "Error: \(error.localizedDescription)"
                    self.onLog?(.error, "MFiEngine", error.localizedDescription)
                }
            }
        }
    }
}
