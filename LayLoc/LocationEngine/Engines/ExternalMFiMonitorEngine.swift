// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

/// Observes legitimate Apple-certified physical MFi external GPS hardware via CoreLocation.
@MainActor
public final class ExternalMFiMonitorEngine: LocationSimulationEngine {
    public let kind: EngineKind = .externalMFiMonitor
    public let displayName = "External MFi Hardware Monitor"
    public let capabilities = EngineCapabilities(
        isSystemWide: true,
        requiresCompanionHost: false,
        requiresMFiCredentials: false,
        requiresPhysicalAccessory: true,
        reportedSourceLabel: "isProducedByAccessory = true (Physical MFi GNSS)",
        summaryKey: "engine.external_mfi.summary",
        limitationsKey: "engine.external_mfi.limitations"
    )

    public private(set) var state: EngineRunState = .idle {
        didSet { onStateChange?(state) }
    }
    public private(set) var communicationStatus: String = "Standby"
    public var onStateChange: ((EngineRunState) -> Void)?
    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    private let observer: CoreLocationObserver

    public init(observer: CoreLocationObserver) {
        self.observer = observer
    }

    public func start(target: SimulatedTargetLocation) async throws {
        state = .active
        let isAcc = observer.latest?.isProducedByAccessory == true
        communicationStatus = isAcc ? "Physical MFi GPS Active" : "Waiting for External MFi GNSS Accessory"
        onLog?(.info, "ExternalMFi", communicationStatus)
    }

    public func update(target: SimulatedTargetLocation) async throws {
        let isAcc = observer.latest?.isProducedByAccessory == true
        communicationStatus = isAcc ? "Physical MFi GPS Active" : "No External MFi GNSS Detected"
    }

    public func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async {
        state = .idle
        communicationStatus = "Standby"
    }

    public func runSelfTest() async -> EngineSelfTestReport {
        let isAcc = observer.latest?.isProducedByAccessory == true
        return EngineSelfTestReport(
            engineKind: kind,
            passed: isAcc,
            summary: isAcc ? "Physical MFi accessory feed detected." : "No physical MFi GNSS accessory currently delivering coordinates.",
            checks: ["CoreLocation isProducedByAccessory=\(isAcc)"]
        )
    }
}
