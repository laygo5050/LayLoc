// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import CoreLocation
import Foundation

@MainActor
public final class JoystickController: ObservableObject {
    @Published public private(set) var currentLocation: SimulatedTargetLocation
    @Published public var maxSpeedMps: Double = 3.0
    @Published public private(set) var magnitude: Double = 0.0
    @Published public private(set) var headingDegrees: Double = 0.0
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var totalDistanceMeters: Double = 0.0
    @Published public private(set) var isActive: Bool = false

    public init(initialLocation: SimulatedTargetLocation) {
        self.currentLocation = initialLocation
    }

    public func reset(to location: SimulatedTargetLocation) {
        currentLocation = location
        magnitude = 0.0
        totalDistanceMeters = 0.0
        isPaused = false
    }

    public func setVector(magnitude: Double, headingDegrees: Double) {
        self.magnitude = min(1.0, max(0.0, magnitude))
        self.headingDegrees = (headingDegrees.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
        self.isActive = self.magnitude > 0.01
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
    }

    public func stop() {
        magnitude = 0.0
        isActive = false
        isPaused = false
        currentLocation.speedKnots = 0.0
    }

    @discardableResult
    public func step(deltaTime dt: TimeInterval) -> SimulatedTargetLocation {
        guard isActive, !isPaused, magnitude > 0.01, dt > 0 else {
            currentLocation.speedKnots = 0.0
            return currentLocation
        }
        let speed = max(0.1, maxSpeedMps) * magnitude
        let stepDist = speed * dt
        let next = GeodesicMath.destinationPoint(
            from: currentLocation.coordinate,
            distanceMeters: stepDist,
            bearingDegrees: headingDegrees
        )
        totalDistanceMeters += stepDist
        currentLocation = SimulatedTargetLocation(
            latitude: next.latitude,
            longitude: next.longitude,
            altitude: currentLocation.altitude,
            speedKnots: speed * 1.9438444924406,
            courseDegrees: headingDegrees
        )
        return currentLocation
    }
}
