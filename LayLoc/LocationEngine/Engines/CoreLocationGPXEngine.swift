// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

/// App-scoped / Xcode GPX test engine. Generates valid GPX 1.1 files for Xcode/Simulator
/// and emits deterministic simulated target coordinates inside LayLoc's QA harness without
/// claiming system-wide injection over third-party apps.
@MainActor
public final class CoreLocationGPXEngine: LocationSimulationEngine {
    public let kind: EngineKind = .coreLocationGPX
    public let displayName = "CoreLocation GPX (App/Xcode Test)"
    public let capabilities = EngineCapabilities(
        isSystemWide: false,
        requiresCompanionHost: false,
        requiresMFiCredentials: false,
        requiresPhysicalAccessory: false,
        reportedSourceLabel: "App-Scoped / Xcode GPX 1.1",
        summaryKey: "engine.gpx.summary",
        limitationsKey: "engine.gpx.limitations"
    )

    public private(set) var state: EngineRunState = .idle {
        didSet { onStateChange?(state) }
    }
    public private(set) var communicationStatus: String = "Local GPX Generator"
    public private(set) var lastExportedGPXURL: URL?
    public var onStateChange: ((EngineRunState) -> Void)?
    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    public init() {}

    public func start(target: SimulatedTargetLocation) async throws {
        state = .starting
        try await update(target: target)
        state = .active
        onLog?(.info, "GPXEngine", "App-scoped GPX test engine active (Xcode Simulator / QA harness only).")
    }

    public func update(target: SimulatedTargetLocation) async throws {
        let route = SavedRoute(
            name: "LayLoc_ActiveTarget",
            points: [RouteWaypoint(latitude: target.latitude, longitude: target.longitude, altitude: target.altitude)]
        )
        let data = try GPXCodec.export(route: route)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LayLoc_ActiveTarget.gpx")
        try data.write(to: url, options: .atomic)
        lastExportedGPXURL = url
        communicationStatus = "GPX 1.1 Ready (\(url.lastPathComponent))"
    }

    public func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async {
        state = .stopping
        communicationStatus = "Idle"
        state = .idle
        onLog?(.info, "GPXEngine", "App-scoped GPX engine stopped.")
    }

    public func runSelfTest() async -> EngineSelfTestReport {
        do {
            let route = SavedRoute(
                name: "SelfTest",
                points: [
                    RouteWaypoint(latitude: 31.2304, longitude: 121.4737, altitude: 15.0),
                    RouteWaypoint(latitude: 31.2314, longitude: 121.4747, altitude: 16.0),
                ]
            )
            let xml = try GPXCodec.export(route: route)
            let parsed = try GPXCodec.parse(data: xml)
            let ok = parsed.points.count == 2
            return EngineSelfTestReport(
                engineKind: kind,
                passed: ok,
                summary: ok ? "GPX 1.1 export/parse roundtrip verified." : "GPX roundtrip mismatch.",
                checks: ["Exported \(xml.count) bytes", "Parsed \(parsed.points.count) waypoints"]
            )
        } catch {
            return EngineSelfTestReport(
                engineKind: kind,
                passed: false,
                summary: error.localizedDescription,
                checks: ["GPX codec threw: \(error.localizedDescription)"]
            )
        }
    }
}
