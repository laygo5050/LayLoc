// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import CoreLocation
import Foundation

@MainActor
public final class PermissionManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published public private(set) var authorizationStatus: CLAuthorizationStatus
    @Published public private(set) var accuracyAuthorization: CLAccuracyAuthorization
    @Published public private(set) var isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled

    private let manager = CLLocationManager()
    public var onPermissionChanged: ((CLAuthorizationStatus, CLAccuracyAuthorization) -> Void)?
    private var powerObserver: NSObjectProtocol?

    public override init() {
        self.authorizationStatus = manager.authorizationStatus
        self.accuracyAuthorization = manager.accuracyAuthorization
        super.init()
        manager.delegate = self
        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    deinit {
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
        }
    }

    public func requestWhenInUse() {
        manager.requestWhenInUseAuthorization()
    }

    public func requestAlways() {
        manager.requestAlwaysAuthorization()
    }

    public var isAuthorizedForSimulation: Bool {
        authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse
    }

    public var hasAlwaysPermission: Bool {
        authorizationStatus == .authorizedAlways
    }

    public var hasFullAccuracy: Bool {
        accuracyAuthorization == .fullAccuracy
    }

    public var statusDisplayText: String {
        switch authorizationStatus {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "When In Use"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not Determined"
        @unknown default: return "Unknown"
        }
    }

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let auth = manager.authorizationStatus
        let acc = manager.accuracyAuthorization
        Task { @MainActor in
            self.authorizationStatus = auth
            self.accuracyAuthorization = acc
            self.onPermissionChanged?(auth, acc)
        }
    }
}
