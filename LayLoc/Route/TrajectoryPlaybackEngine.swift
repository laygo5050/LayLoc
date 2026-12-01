// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import Foundation

public final class TrajectoryPlaybackEngine {
    private let forwardPoints: [RouteWaypoint]
    private var activePoints: [RouteWaypoint]
    private var segmentLengths: [Double] = []
    private var totalLegMeters: Double = 0.001

    private var speedMps: Double
    private var loopMode: RoutePlaybackMode
    private var state: TrajectoryState = .idle
    private var distanceAlongLeg: Double = 0
    private var totalDistanceCovered: Double = 0
    private var reverseLeg = false
    private var lapCount = 0

    public init?(points: [RouteWaypoint], speedMps: Double = 3.0, loopMode: RoutePlaybackMode = .once) {
        guard points.count >= 2 else { return nil }
        self.forwardPoints = points
        self.activePoints = points
        self.speedMps = max(0.1, speedMps)
        self.loopMode = loopMode
        recomputeSegments()
    }

    private func recomputeSegments() {
        segmentLengths.removeAll(keepingCapacity: true)
        var total = 0.0
        for i in 0..<(activePoints.count - 1) {
            let d = GeodesicMath.distanceMeters(from: activePoints[i].coordinate, to: activePoints[i + 1].coordinate)
            segmentLengths.append(d)
            total += d
        }
        totalLegMeters = max(total, 0.001)
    }

    public func start(fromProgressFraction fraction: Double = 0.0) -> TrajectoryProgress {
        let clamped = min(0.99, max(0.0, fraction))
        reverseLeg = false
        activePoints = forwardPoints
        recomputeSegments()
        distanceAlongLeg = clamped * totalLegMeters
        totalDistanceCovered = 0
        lapCount = 0
        state = .playing
        return snapshot()
    }

    public func setSpeed(_ mps: Double) {
        speedMps = max(0.1, mps)
    }

    public func setLoopMode(_ mode: RoutePlaybackMode) {
        loopMode = mode
    }

    public func setPaused(_ paused: Bool) {
        guard state == .playing || state == .paused else { return }
        state = paused ? .paused : .playing
    }

    public func cancel() -> TrajectoryProgress {
        state = .cancelled
        return snapshot()
    }

    public func advance(deltaTime dt: TimeInterval) -> TrajectoryProgress {
        guard state == .playing, dt > 0 else {
            return snapshot()
        }
        let stepMeters = speedMps * dt
        distanceAlongLeg += stepMeters
        totalDistanceCovered += stepMeters

        while distanceAlongLeg >= totalLegMeters {
            switch loopMode {
            case .once:
                distanceAlongLeg = totalLegMeters
                lapCount = 1
                state = .completed
                return snapshot()
            case .loop:
                distanceAlongLeg -= totalLegMeters
                lapCount += 1
            case .roundTrip:
                distanceAlongLeg -= totalLegMeters
                reverseLeg.toggle()
                activePoints = reverseLeg ? forwardPoints.reversed() : forwardPoints
                recomputeSegments()
                if !reverseLeg {
                    lapCount += 1
                }
            }
        }
        return snapshot()
    }

    public func snapshot() -> TrajectoryProgress {
        var remaining = min(distanceAlongLeg, totalLegMeters)
        var segIdx = 0
        while segIdx < segmentLengths.count - 1 && remaining > segmentLengths[segIdx] {
            remaining -= segmentLengths[segIdx]
            segIdx += 1
        }
        let a = activePoints[segIdx]
        let b = activePoints[segIdx + 1]
        let segLen = max(segmentLengths[segIdx], 1e-6)
        let t = min(1.0, max(0.0, remaining / segLen))
        let lat = a.latitude + (b.latitude - a.latitude) * t
        let lon = a.longitude + (b.longitude - a.longitude) * t
        let alt = a.altitude + (b.altitude - a.altitude) * t
        let course = GeodesicMath.bearingDegrees(from: a.coordinate, to: b.coordinate)
        let knots = (state == .playing ? speedMps : 0.0) * 1.9438444924406

        let loc = SimulatedTargetLocation(
            latitude: lat,
            longitude: lon,
            altitude: alt,
            speedKnots: knots,
            courseDegrees: course
        )
        let frac = min(1.0, max(0.0, distanceAlongLeg / totalLegMeters))
        let eta: TimeInterval? = loopMode == .once
            ? max(0.0, (totalLegMeters - distanceAlongLeg) / speedMps)
            : nil

        return TrajectoryProgress(
            currentLocation: loc,
            distanceCoveredMeters: totalDistanceCovered,
            totalLegMeters: totalLegMeters,
            progressFraction: frac,
            etaSeconds: eta,
            lapCount: lapCount,
            state: state
        )
    }
}
