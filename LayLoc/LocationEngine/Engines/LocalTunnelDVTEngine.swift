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

    public init(ok: Bool, udid: String?, error: String?) {
        self.ok = ok
        self.udid = udid
        self.error = error
    }
}

private struct RustTunnelResponse: Decodable {
    let ok: Bool
    let mode: String?
    let code: String?
    let error: String?
    let detail: String?
    let udid: String?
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
            return PairingValidationResult(ok: decoded.ok, udid: decoded.udid, error: decoded.error)
        }
        return PairingValidationResult(ok: false, udid: nil, error: "Failed to parse validation response.")
        #else
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           plist["HostCertificate"] != nil || plist["DeviceCertificate"] != nil || plist["HostID"] != nil {
            let udid = plist["UDID"] as? String
            return PairingValidationResult(ok: true, udid: udid, error: nil)
        }
        return PairingValidationResult(ok: false, udid: nil, error: "Invalid mobiledevicepairing plist format.")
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
        let host = tunnelHostIP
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
        let host = tunnelHostIP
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
        let detail = res.error ?? "Native tunnel failed (\(res.code ?? "UNKNOWN"))."
        let err = DiagnosticErrorCatalog.localTunnelFailed(detail: detail)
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
