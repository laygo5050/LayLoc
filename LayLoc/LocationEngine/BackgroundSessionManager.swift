// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

import Combine
import CoreLocation
import Foundation
import UIKit

public struct InterruptedSessionSnapshot: Codable, Equatable, Sendable {
    public let engineKind: EngineKind
    public let target: SimulatedTargetLocation
    public let placeTitle: String
    public let savedAt: Date
}

/// Manages iOS-compliant background execution solely via `UIBackgroundModes: location`
/// (and `CLBackgroundActivitySession` on iOS 17+) without silent audio playback.
/// Never promises permanent daemon-like residency prohibited by iOS sandbox policy.
@MainActor
public final class BackgroundSessionManager: ObservableObject {
    @Published public private(set) var isBackgroundGranted: Bool = false
    @Published public private(set) var showsIndicator: Bool = true
    @Published public private(set) var interruptedSnapshot: InterruptedSessionSnapshot?

    private var backgroundActivitySession: AnyObject?
    private var transientTaskID: UIBackgroundTaskIdentifier = .invalid
    private let storage: LocalStorageManager
    private let recoveryFile = "interrupted_session.json"

    public var onLog: ((DiagnosticLogLevel, String, String) -> Void)?

    public init(storage: LocalStorageManager) {
        self.storage = storage
        self.interruptedSnapshot = storage.load(InterruptedSessionSnapshot.self, fileName: recoveryFile)
    }

    public func beginSession(
        observer: CoreLocationObserver,
        permission: PermissionManager,
        hideIndicatorWhenAlways: Bool
    ) {
        guard permission.isAuthorizedForSimulation else {
            isBackgroundGranted = false
            onLog?(.warning, "Background", "Location permission missing; background execution unavailable.")
            return
        }

        let effectiveIndicator = permission.hasAlwaysPermission ? !hideIndicatorWhenAlways : true
        showsIndicator = effectiveIndicator

        if effectiveIndicator, #available(iOS 17.0, *), backgroundActivitySession == nil {
            backgroundActivitySession = CLBackgroundActivitySession()
        }
        observer.startObserving(allowBackground: true, showIndicator: effectiveIndicator)
        isBackgroundGranted = true
        onLog?(.info, "Background", "Started native location background mode (indicator=\(effectiveIndicator)).")
    }

    public func acquireTransientBridgeTask(name: String = "LayLoc.Teardown") {
        endTransientBridgeTask()
        transientTaskID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                self?.endTransientBridgeTask()
            }
        }
    }

    public func endTransientBridgeTask() {
        if transientTaskID != .invalid {
            let id = transientTaskID
            transientTaskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    public func stopSession(observer: CoreLocationObserver) {
        observer.stopObserving()
        if #available(iOS 17.0, *) {
            (backgroundActivitySession as? CLBackgroundActivitySession)?.invalidate()
        }
        backgroundActivitySession = nil
        isBackgroundGranted = false
        endTransientBridgeTask()
        clearInterruptedSnapshot()
        onLog?(.info, "Background", "Released background location assertions.")
    }

    public func saveInterruptedSnapshot(engineKind: EngineKind, target: SimulatedTargetLocation, title: String) {
        let snap = InterruptedSessionSnapshot(engineKind: engineKind, target: target, placeTitle: title, savedAt: Date())
        interruptedSnapshot = snap
        try? storage.save(snap, fileName: recoveryFile)
    }

    public func clearInterruptedSnapshot() {
        interruptedSnapshot = nil
        try? storage.save(Optional<InterruptedSessionSnapshot>.none, fileName: recoveryFile)
    }
}
