// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public struct BridgeConnectionCheck: Sendable {
    public let paired: Bool
    public let deviceAttached: Bool
    public let summary: String

    public init(paired: Bool, deviceAttached: Bool, summary: String) {
        self.paired = paired
        self.deviceAttached = deviceAttached
        self.summary = summary
    }
}

@MainActor
public final class DeveloperHostBridgeEngine: LocationSimulationEngine {
    public let kind: EngineKind = .developerHostBridge
    public let displayName = "Developer Host Bridge"
    public let capabilities = EngineCapabilities(
        isSystemWide: true,
        requiresCompanionHost: true,
        requiresMFiCredentials: false,
        requiresPhysicalAccessory: false,
        reportedSourceLabel: "isSimulatedBySoftware = true (Apple Developer DVT)",
        summaryKey: "engine.bridge.summary",
        limitationsKey: "engine.bridge.limitations"
    )

    public private(set) var state: EngineRunState = .idle {
        didSet { onStateChange?(state) }
    }
    public private(set) var communicationStatus: String = "Idle"
    public var onStateChange: ((EngineRunState) -> Void)?
    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    public var bridgeEndpointURLString: String = "http://127.0.0.1:18492"
    public var bearerToken: String = ""

    private let client = DeveloperBridgeClient()

    public init() {}

    public func start(target: SimulatedTargetLocation) async throws {
        state = .starting
        try await pushCoordinate(target, isStart: true)
    }

    public func update(target: SimulatedTargetLocation) async throws {
        try await pushCoordinate(target, isStart: false)
    }

    public func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async {
        state = .stopping
        if let url = URL(string: bridgeEndpointURLString), !bearerToken.isEmpty {
            _ = try? await client.clearLocation(baseURL: url, token: bearerToken)
        }
        communicationStatus = "Disconnected"
        state = .idle
        onLog?(.info, "BridgeEngine", "Cleared Developer DVT location and restored real GPS.")
    }

    public func verifyBridgeConnection() async -> BridgeConnectionCheck {
        guard let url = URL(string: bridgeEndpointURLString), PrivacyGuard.isAuthorizedBridgeURL(url) else {
            return BridgeConnectionCheck(
                paired: false,
                deviceAttached: false,
                summary: L10n.tr("pair.error.invalid_url")
            )
        }
        do {
            let healthy = try await client.probeHealth(baseURL: url)
            let status = try await client.fetchStatus(baseURL: url, token: bearerToken)
            let summary = status.device_attached
                ? L10n.tr("pair.status.ready_with_device")
                : L10n.tr("pair.status.paired_no_usb")
            return BridgeConnectionCheck(
                paired: healthy,
                deviceAttached: status.device_attached,
                summary: summary
            )
        } catch {
            return BridgeConnectionCheck(
                paired: false,
                deviceAttached: false,
                summary: error.localizedDescription
            )
        }
    }

    public func runSelfTest() async -> EngineSelfTestReport {
        var checks: [String] = []
        guard let url = URL(string: bridgeEndpointURLString), PrivacyGuard.isAuthorizedBridgeURL(url) else {
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: "Invalid or insecure bridge URL.",
                checks: ["URL validation failed: \(bridgeEndpointURLString)"]
            )
        }
        checks.append("URL validated: \(url.absoluteString)")
        do {
            let healthy = try await client.probeHealth(baseURL: url)
            checks.append("Health endpoint reachable: \(healthy)")
            let status = try await client.fetchStatus(baseURL: url, token: bearerToken)
            checks.append("Backend=\(status.backend_name), device_attached=\(status.device_attached)")
            return EngineSelfTestReport(
                engineKind: kind,
                passed: healthy && status.device_attached,
                summary: status.device_attached
                    ? "Developer bridge connected to attached iOS device."
                    : "Bridge reachable in dry-run mode (no physical iOS device attached).",
                checks: checks
            )
        } catch {
            checks.append("Error: \(error.localizedDescription)")
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: error.localizedDescription,
                checks: checks
            )
        }
    }

    private func pushCoordinate(_ target: SimulatedTargetLocation, isStart: Bool) async throws {
        guard let url = URL(string: bridgeEndpointURLString), PrivacyGuard.isAuthorizedBridgeURL(url) else {
            let err = DiagnosticErrorCatalog.bridgeUnreachable(detail: "Invalid URL \(bridgeEndpointURLString)")
            state = .failed(err)
            throw EngineFailure.structured(err)
        }
        do {
            let res = try await client.setLocation(baseURL: url, token: bearerToken, target: target)
            communicationStatus = "\(res.backend_name) | attached=\(res.device_attached)"
            if !res.device_attached {
                let err = DiagnosticErrorCatalog.bridgeNoDeviceAttached()
                state = .failed(err)
                onLog?(.warning, "BridgeEngine", "Bridge responded in dry-run mode with device_attached=false.")
                throw EngineFailure.structured(err)
            }
            state = .active
            if isStart {
                onLog?(.info, "BridgeEngine", "Developer DVT location injection active via \(res.backend_name).")
            }
        } catch let failure as EngineFailure {
            throw failure
        } catch {
            let err = DiagnosticErrorCatalog.bridgeUnreachable(detail: error.localizedDescription)
            communicationStatus = "Error: \(error.localizedDescription)"
            state = .failed(err)
            onLog?(.error, "BridgeEngine", err.detail)
            throw EngineFailure.structured(err)
        }
    }
}
