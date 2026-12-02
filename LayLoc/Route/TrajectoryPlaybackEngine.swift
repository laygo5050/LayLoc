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

    public var smoothTurnsEnabled: Bool = true
    public private(set) var currentSpeedMps: Double

    public init?(points: [RouteWaypoint], speedMps: Double = 3.0, loopMode: RoutePlaybackMode = .once) {
        guard points.count >= 2 else { return nil }
        self.forwardPoints = points
        self.activePoints = points
        let clampedSpeed = max(0.1, speedMps)
        self.speedMps = clampedSpeed
        self.currentSpeedMps = clampedSpeed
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
        currentSpeedMps = speedMps * cornerSpeedMultiplier(atDistance: distanceAlongLeg)
        state = .playing
        return snapshot()
    }

    public func setSpeed(_ mps: Double) {
        speedMps = max(0.1, mps)
        currentSpeedMps = speedMps * cornerSpeedMultiplier(atDistance: distanceAlongLeg)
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
        let effectiveSpeed = speedMps * cornerSpeedMultiplier(atDistance: distanceAlongLeg)
        currentSpeedMps = effectiveSpeed
        let stepMeters = effectiveSpeed * dt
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
        currentSpeedMps = speedMps * cornerSpeedMultiplier(atDistance: distanceAlongLeg)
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
        let course = smoothedCourse(segmentIndex: segIdx, remainingMeters: remaining)
        let knots = (state == .playing ? currentSpeedMps : 0.0) * 1.9438444924406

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

    private func cornerSpeedMultiplier(atDistance dist: Double) -> Double {
        guard smoothTurnsEnabled, activePoints.count >= 3 else { return 1.0 }
        let cornerRadiusMeters = 15.0
        var minMultiplier = 1.0
        var cumulative = 0.0

        for idx in 1..<(activePoints.count - 1) {
            cumulative += segmentLengths[idx - 1]
            let delta = abs(dist - cumulative)
            if delta >= cornerRadiusMeters { continue }

            let b1 = GeodesicMath.bearingDegrees(from: activePoints[idx - 1].coordinate, to: activePoints[idx].coordinate)
            let b2 = GeodesicMath.bearingDegrees(from: activePoints[idx].coordinate, to: activePoints[idx + 1].coordinate)
            let turnDeg = abs(((b2 - b1 + 540.0).truncatingRemainder(dividingBy: 360.0)) - 180.0)
            guard turnDeg > 25.0 else { continue }

            let minFactor = max(0.35, 1.0 - (turnDeg / 180.0) * 0.65)
            let u = delta / cornerRadiusMeters
            let blend = minFactor + (1.0 - minFactor) * 0.5 * (1.0 - cos(u * .pi))
            minMultiplier = min(minMultiplier, blend)
        }
        return min(1.0, max(0.35, minMultiplier))
    }

    private func smoothedCourse(segmentIndex segIdx: Int, remainingMeters remaining: Double) -> Double {
        let baseCourse = GeodesicMath.bearingDegrees(
            from: activePoints[segIdx].coordinate,
            to: activePoints[segIdx + 1].coordinate
        )
        guard smoothTurnsEnabled, activePoints.count >= 3 else {
            return baseCourse
        }
        let blendZoneMeters = 6.0
        let segLen = segmentLengths[segIdx]

        if segIdx > 0, remaining < blendZoneMeters {
            let prevCourse = GeodesicMath.bearingDegrees(
                from: activePoints[segIdx - 1].coordinate,
                to: activePoints[segIdx].coordinate
            )
            let alpha = 0.5 + 0.5 * (remaining / blendZoneMeters)
            return interpolateBearing(from: prevCourse, to: baseCourse, fraction: alpha)
        }
        if segIdx + 1 < segmentLengths.count, segLen - remaining < blendZoneMeters {
            let nextCourse = GeodesicMath.bearingDegrees(
                from: activePoints[segIdx + 1].coordinate,
                to: activePoints[segIdx + 2].coordinate
            )
            let alpha = 0.5 * (1.0 - (segLen - remaining) / blendZoneMeters)
            return interpolateBearing(from: baseCourse, to: nextCourse, fraction: alpha)
        }
        return baseCourse
    }

    private func interpolateBearing(from b1: Double, to b2: Double, fraction t: Double) -> Double {
        let diff = ((b2 - b1 + 540.0).truncatingRemainder(dividingBy: 360.0)) - 180.0
        let raw = (b1 + diff * min(1.0, max(0.0, t))).truncatingRemainder(dividingBy: 360.0)
        return raw < 0 ? raw + 360.0 : raw
    }
}
