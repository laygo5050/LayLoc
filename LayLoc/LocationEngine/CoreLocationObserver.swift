// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import CoreLocation
import Foundation

public struct MeasuredLocationSnapshot: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double
    public let horizontalAccuracy: Double
    public let verticalAccuracy: Double
    public let speedMps: Double
    public let courseDegrees: Double
    public let timestamp: Date
    public let isSimulatedBySoftware: Bool?
    public let isProducedByAccessory: Bool?

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public var sourceSummary: String {
        let sim = isSimulatedBySoftware.map { $0 ? "true" : "false" } ?? "nil"
        let acc = isProducedByAccessory.map { $0 ? "true" : "false" } ?? "nil"
        return "isSimulatedBySoftware=\(sim), isProducedByAccessory=\(acc)"
    }
}

@MainActor
public final class CoreLocationObserver: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published public private(set) var latest: MeasuredLocationSnapshot?
    @Published public private(set) var lastRealBaseline: SimulatedTargetLocation?
    @Published public private(set) var isObserving: Bool = false

    private let manager = CLLocationManager()
    public var onMeasurement: ((MeasuredLocationSnapshot) -> Void)?

    public override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    public func startObserving(allowBackground: Bool, showIndicator: Bool) {
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        manager.allowsBackgroundLocationUpdates = allowBackground
        manager.showsBackgroundLocationIndicator = showIndicator
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.startUpdatingLocation()
        isObserving = true
    }

    public func nudgeAccuracy() {
        guard isObserving else { return }
        manager.desiredAccuracy = kCLLocationAccuracyBest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.isObserving else { return }
            self.manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        }
    }

    public func stopObserving() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        isObserving = false
    }

    public func requestSingleRealFix() {
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        manager.requestLocation()
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let snap = MeasuredLocationSnapshot(
            latitude: loc.coordinate.latitude,
            longitude: loc.coordinate.longitude,
            altitude: loc.altitude,
            horizontalAccuracy: loc.horizontalAccuracy,
            verticalAccuracy: loc.verticalAccuracy,
            speedMps: max(0, loc.speed),
            courseDegrees: loc.course >= 0 ? loc.course : 0,
            timestamp: loc.timestamp,
            isSimulatedBySoftware: loc.sourceInformation?.isSimulatedBySoftware,
            isProducedByAccessory: loc.sourceInformation?.isProducedByAccessory
        )
        Task { @MainActor in
            self.latest = snap
            if snap.isSimulatedBySoftware != true && snap.isProducedByAccessory != true {
                self.lastRealBaseline = SimulatedTargetLocation(
                    latitude: snap.latitude,
                    longitude: snap.longitude,
                    altitude: snap.altitude
                )
            }
            self.onMeasurement?(snap)
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient CoreLocation acquisition failure is logged via coordinator if needed.
    }
}
