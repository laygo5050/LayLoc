// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import Foundation

public struct RouteWaypoint: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var name: String?

    public init(
        id: UUID = UUID(),
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0,
        name: String? = nil
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.name = name
    }

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

public enum RoutePlaybackMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case once
    case loop
    case roundTrip

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .once: return "route.mode.once"
        case .loop: return "route.mode.loop"
        case .roundTrip: return "route.mode.round_trip"
        }
    }
}

public enum MovementSpeedPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case walking
    case running
    case cycling
    case driving

    public var id: String { rawValue }

    public var defaultSpeedMps: Double {
        switch self {
        case .walking: return 1.4
        case .running: return 3.0
        case .cycling: return 5.5
        case .driving: return 13.9
        }
    }

    public var localizationKey: String {
        switch self {
        case .walking: return "speed.walking"
        case .running: return "speed.running"
        case .cycling: return "speed.cycling"
        case .driving: return "speed.driving"
        }
    }
}

public struct SavedRoute: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var points: [RouteWaypoint]
    public var playbackMode: RoutePlaybackMode
    public var speedMps: Double
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        points: [RouteWaypoint],
        playbackMode: RoutePlaybackMode = .once,
        speedMps: Double = 3.0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.playbackMode = playbackMode
        self.speedMps = speedMps
        self.createdAt = createdAt
    }

    public var totalDistanceMeters: Double {
        GeodesicMath.polylineDistanceMeters(points.map(\.coordinate))
    }
}

public enum TrajectoryState: String, Equatable, Sendable {
    case idle
    case playing
    case paused
    case completed
    case cancelled
}

public struct TrajectoryProgress: Equatable, Sendable {
    public let currentLocation: SimulatedTargetLocation
    public let distanceCoveredMeters: Double
    public let totalLegMeters: Double
    public let progressFraction: Double
    public let etaSeconds: TimeInterval?
    public let lapCount: Int
    public let state: TrajectoryState
}
