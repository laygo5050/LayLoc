// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import Foundation
import SwiftUI
import UIKit

@MainActor
public final class LocationEngineCoordinator: ObservableObject {
    @Published public var selectedEngineKind: EngineKind = .localTunnelDVT {
        didSet {
            UserDefaults.standard.set(selectedEngineKind.rawValue, forKey: "layloc.selectedEngine")
            refreshDiagnosticSnapshot()
        }
    }
    @Published public var targetLocation: SimulatedTargetLocation
    @Published public var targetTitle: String = "Shanghai"
    @Published public var useGCJ02DisplayConversion: Bool = true {
        didSet { UserDefaults.standard.set(useGCJ02DisplayConversion, forKey: "layloc.gcj02") }
    }
    @Published public var hideBackgroundIndicatorWhenAlways: Bool = false {
        didSet { UserDefaults.standard.set(hideBackgroundIndicatorWhenAlways, forKey: "layloc.hideBgIndicator") }
    }
    @Published public private(set) var engineState: EngineRunState = .idle
    @Published public private(set) var measuredLocation: MeasuredLocationSnapshot?
    @Published public private(set) var realBaselineLocation: SimulatedTargetLocation?
    @Published public private(set) var diagnosticSnapshot = DiagnosticSnapshot()
    @Published public private(set) var trajectoryProgress: TrajectoryProgress?
    @Published public private(set) var activeRoute: SavedRoute?
    @Published public var deterministicReplayEnabled: Bool = true
    @Published public var smoothTurnsEnabled: Bool = true

    public let registry: LocationEngineRegistry
    public let observer: CoreLocationObserver
    public let backgroundManager: BackgroundSessionManager
    public let permissionManager: PermissionManager
    public let logger: StructuredLogger
    public let historyRepository: HistoryRepository
    public let joystickController: JoystickController

    private var trajectoryEngine: TrajectoryPlaybackEngine?
    private var tickTimer: Timer?
    private var sessionStartedAt: Date?
    private var lastForegroundRefreshAt: Date?
    private var activePlaybackMode: RoutePlaybackMode = .once

    public init(
        registry: LocationEngineRegistry,
        observer: CoreLocationObserver,
        backgroundManager: BackgroundSessionManager,
        permissionManager: PermissionManager,
        logger: StructuredLogger,
        historyRepository: HistoryRepository
    ) {
        self.registry = registry
        self.observer = observer
        self.backgroundManager = backgroundManager
        self.permissionManager = permissionManager
        self.logger = logger
        self.historyRepository = historyRepository

        let initial = SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737, altitude: 12.0)
        self.targetLocation = initial
        self.joystickController = JoystickController(initialLocation: initial)

        if let rawKind = UserDefaults.standard.string(forKey: "layloc.selectedEngine"),
           let kind = EngineKind(rawValue: rawKind) {
            self.selectedEngineKind = kind
        }
        if UserDefaults.standard.object(forKey: "layloc.gcj02") != nil {
            self.useGCJ02DisplayConversion = UserDefaults.standard.bool(forKey: "layloc.gcj02")
        }
        self.hideBackgroundIndicatorWhenAlways = UserDefaults.standard.bool(forKey: "layloc.hideBgIndicator")

        wireCallbacks()
        refreshDiagnosticSnapshot()
    }

    private func wireCallbacks() {
        for engine in registry.allEngines {
            engine.onStateChange = { [weak self, weak engine] newState in
                guard let self, let engine, engine.kind == self.selectedEngineKind else { return }
                self.engineState = newState
                self.refreshDiagnosticSnapshot()
            }
            engine.onLog = { [weak self] level, category, msg in
                self?.logger.log(level, category: category, msg)
            }
        }

        observer.onMeasurement = { [weak self] snap in
            guard let self else { return }
            self.measuredLocation = snap
            self.realBaselineLocation = self.observer.lastRealBaseline
            self.evaluateMeasuredAccuracy(snap)
            self.refreshDiagnosticSnapshot()
        }

        permissionManager.onPermissionChanged = { [weak self] auth, acc in
            guard let self else { return }
            self.logger.log(.info, category: "Permission", "Authorization changed: \(self.permissionManager.statusDisplayText), fullAccuracy=\(acc == .fullAccuracy)")
            if auth == .denied || auth == .restricted {
                let err = DiagnosticErrorCatalog.permissionDenied()
                if self.engineState.isRunning {
                    self.engineState = .failed(err)
                }
            }
            self.refreshDiagnosticSnapshot()
        }
    }

    public var activeEngine: (any LocationSimulationEngine)? {
        registry.engine(for: selectedEngineKind)
    }

    public func setTargetCoordinate(
        latitude: Double,
        longitude: Double,
        altitude: Double? = nil,
        title: String? = nil,
        inputIsGCJ02FromMap: Bool = false
    ) {
        let canonicalCoord: CLLocationCoordinate2D
        if inputIsGCJ02FromMap && useGCJ02DisplayConversion {
            canonicalCoord = CoordinateTransform.gcj02ToWGS84(lat: latitude, lon: longitude)
        } else {
            canonicalCoord = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        let next = SimulatedTargetLocation(
            latitude: canonicalCoord.latitude,
            longitude: canonicalCoord.longitude,
            altitude: altitude ?? targetLocation.altitude
        )
        targetLocation = next
        if let title, !title.isEmpty {
            targetTitle = title
        }
        joystickController.reset(to: next)

        if engineState.isRunning {
            Task { [weak self] in
                try? await self?.activeEngine?.update(target: next)
            }
        }
        refreshDiagnosticSnapshot()
    }

    public func startFixedSimulation() async {
        guard let engine = activeEngine else { return }
        if permissionManager.authorizationStatus == .notDetermined {
            permissionManager.requestAlways()
        }
        backgroundManager.beginSession(
            observer: observer,
            permission: permissionManager,
            hideIndicatorWhenAlways: hideBackgroundIndicatorWhenAlways
        )
        sessionStartedAt = Date()
        do {
            try await engine.start(target: targetLocation)
            engineState = engine.state
            historyRepository.recordLocation(
                LocationHistoryEntry(
                    title: targetTitle,
                    latitude: targetLocation.latitude,
                    longitude: targetLocation.longitude,
                    altitude: targetLocation.altitude,
                    engineID: engine.kind.rawValue
                )
            )
            backgroundManager.saveInterruptedSnapshot(
                engineKind: engine.kind,
                target: targetLocation,
                title: targetTitle
            )
        } catch let failure as EngineFailure {
            engineState = .failed(failure.structuredError)
            diagnosticSnapshot.latestError = failure.structuredError
        } catch {
            logger.log(.error, category: "Coordinator", error.localizedDescription)
        }
        refreshDiagnosticSnapshot()
    }

    public func stopAndRestoreRealLocation() async {
        stopMotionLoop()
        trajectoryEngine = nil
        trajectoryProgress = nil
        joystickController.stop()

        if let engine = activeEngine {
            await engine.stopAndRestore(fallbackRealLocation: realBaselineLocation)
            engineState = engine.state
        } else {
            engineState = .idle
        }
        backgroundManager.stopSession(observer: observer)
        observer.requestSingleRealFix()
        sessionStartedAt = nil
        refreshDiagnosticSnapshot()
    }

    public func startTrajectory(route: SavedRoute, mode: RoutePlaybackMode, speedMps: Double, startFraction: Double = 0) async {
        guard let engine = TrajectoryPlaybackEngine(points: route.points, speedMps: speedMps, loopMode: mode) else { return }
        engine.smoothTurnsEnabled = smoothTurnsEnabled
        activeRoute = route
        activePlaybackMode = mode
        trajectoryEngine = engine
        let initialProgress = engine.start(fromProgressFraction: startFraction)
        trajectoryProgress = initialProgress
        targetLocation = initialProgress.currentLocation

        if !engineState.isRunning {
            await startFixedSimulation()
        }
        startMotionLoop()
    }

    public func setTrajectoryPaused(_ paused: Bool) {
        trajectoryEngine?.setPaused(paused)
        if let snap = trajectoryEngine?.snapshot() {
            trajectoryProgress = snap
        }
    }

    public func setTrajectorySpeed(_ mps: Double) {
        trajectoryEngine?.setSpeed(mps)
    }

    public func cancelTrajectory() {
        stopMotionLoop()
        if let snap = trajectoryEngine?.cancel() {
            trajectoryProgress = snap
            if let activeRoute {
                historyRepository.recordRoute(
                    RouteHistoryEntry(
                        routeName: activeRoute.name,
                        distanceMeters: snap.distanceCoveredMeters,
                        durationSeconds: sessionStartedAt.map { Date().timeIntervalSince($0) } ?? 0,
                        playbackMode: activePlaybackMode.rawValue,
                        completed: snap.state == .completed
                    )
                )
            }
        }
        trajectoryEngine = nil
    }

    public func startJoystickTickingIfNeeded() {
        guard tickTimer == nil else { return }
        startMotionLoop()
    }

    public func handleScenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if engineState.isRunning {
                backgroundManager.saveInterruptedSnapshot(
                    engineKind: selectedEngineKind,
                    target: targetLocation,
                    title: targetTitle
                )
                logger.log(.info, category: "Lifecycle", "App moved to background; saved session snapshot.")
            }
        case .active:
            if engineState.isRunning {
                observer.nudgeAccuracy()
                logger.log(.info, category: "Lifecycle", "App returned to foreground; nudged CoreLocation observer.")
            }
            if engineState == .active, let localTunnel = activeEngine as? LocalTunnelDVTEngine {
                let now = Date()
                if lastForegroundRefreshAt == nil || now.timeIntervalSince(lastForegroundRefreshAt!) >= 3.0 {
                    lastForegroundRefreshAt = now
                    Task { [weak self] in
                        guard let self else { return }
                        await localTunnel.refreshConnectionIfNeeded(target: self.targetLocation)
                        self.refreshDiagnosticSnapshot()
                    }
                }
            }
            refreshDiagnosticSnapshot()
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    public func runActiveEngineSelfTest() async -> EngineSelfTestReport? {
        guard let engine = activeEngine else { return nil }
        let report = await engine.runSelfTest()
        logger.log(report.passed ? .info : .warning, category: "SelfTest", "\(engine.displayName): \(report.summary)")
        refreshDiagnosticSnapshot()
        return report
    }

    private func startMotionLoop() {
        tickTimer?.invalidate()
        let dt = 0.5
        tickTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.tickMotion(deltaTime: dt)
            }
        }
    }

    private func stopMotionLoop() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func tickMotion(deltaTime dt: TimeInterval) async {
        if let traj = trajectoryEngine {
            let snap = traj.advance(deltaTime: dt)
            trajectoryProgress = snap
            targetLocation = snap.currentLocation
            if engineState.isRunning {
                do {
                    try await activeEngine?.update(target: snap.currentLocation)
                } catch {
                    logger.log(.warning, category: "Motion", "Live update error: \(error.localizedDescription)")
                }
            }
            if snap.state == .completed || snap.state == .cancelled {
                stopMotionLoop()
                if let activeRoute {
                    historyRepository.recordRoute(
                        RouteHistoryEntry(
                            routeName: activeRoute.name,
                            distanceMeters: snap.distanceCoveredMeters,
                            durationSeconds: sessionStartedAt.map { Date().timeIntervalSince($0) } ?? 0,
                            playbackMode: activePlaybackMode.rawValue,
                            completed: snap.state == .completed
                        )
                    )
                }
            }
        } else if joystickController.isActive && !joystickController.isPaused {
            let next = joystickController.step(deltaTime: dt)
            targetLocation = next
            if engineState.isRunning {
                do {
                    try await activeEngine?.update(target: next)
                } catch {
                    logger.log(.warning, category: "Motion", "Live update error: \(error.localizedDescription)")
                }
            }
        }
        refreshDiagnosticSnapshot()
    }

    private func evaluateMeasuredAccuracy(_ snap: MeasuredLocationSnapshot) {
        guard engineState == .active, activeEngine?.capabilities.isSystemWide == true else { return }
        let delta = GeodesicMath.distanceMeters(from: targetLocation.coordinate, to: snap.coordinate)
        if delta > 1500.0 && snap.isSimulatedBySoftware != true && snap.isProducedByAccessory != true {
            diagnosticSnapshot.latestError = DiagnosticErrorCatalog.distanceScreeningSuspected(deltaMeters: delta)
        }
    }

    public func refreshDiagnosticSnapshot() {
        let info = Bundle.main.infoDictionary
        let ver = (info?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        let build = (info?["CFBundleVersion"] as? String) ?? "1"
        let targetText = String(format: "%.6f, %.6f (%.1fm)", targetLocation.latitude, targetLocation.longitude, targetLocation.altitude)
        let measuredText = measuredLocation.map {
            String(format: "%.6f, %.6f (%.1fm)", $0.latitude, $0.longitude, $0.altitude)
        } ?? "—"
        let delta = measuredLocation.map {
            GeodesicMath.distanceMeters(from: targetLocation.coordinate, to: $0.coordinate)
        }

        var latestErr: StructuredSimulationError? = diagnosticSnapshot.latestError
        if case .failed(let err) = engineState {
            latestErr = err
        }

        diagnosticSnapshot = DiagnosticSnapshot(
            appVersion: "\(ver) (\(build))",
            iosVersion: UIDevice.current.systemVersion,
            deviceModel: Self.hardwareModelIdentifier(),
            permissionStatus: permissionManager.statusDisplayText,
            accuracyStatus: permissionManager.hasFullAccuracy ? "Full" : "Reduced",
            engineDisplayName: activeEngine?.displayName ?? "None",
            engineState: engineState.displayLabel,
            simulatedCoordinateText: targetText,
            measuredCoordinateText: measuredText,
            systemSourceLabel: measuredLocation?.sourceSummary ?? "No CoreLocation Fix",
            errorDeltaMeters: delta,
            lastLocationUpdateAt: measuredLocation?.timestamp,
            sessionUptimeSeconds: sessionStartedAt.map { Date().timeIntervalSince($0) } ?? 0,
            communicationStatus: activeEngine?.communicationStatus ?? "Idle",
            latestError: latestErr
        )
    }

    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(validatingUTF8: $0) ?? UIDevice.current.model
            }
        }
    }
}
