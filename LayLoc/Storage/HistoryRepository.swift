// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Foundation

public struct LocationHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var engineID: String
    public var recordedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0,
        engineID: String,
        recordedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.engineID = engineID
        self.recordedAt = recordedAt
    }
}

public struct RouteHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var routeName: String
    public var distanceMeters: Double
    public var durationSeconds: TimeInterval
    public var playbackMode: String
    public var completed: Bool
    public var startedAt: Date

    public init(
        id: UUID = UUID(),
        routeName: String,
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        playbackMode: String,
        completed: Bool,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.routeName = routeName
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.playbackMode = playbackMode
        self.completed = completed
        self.startedAt = startedAt
    }
}

@MainActor
public final class HistoryRepository: ObservableObject {
    @Published public private(set) var locationHistory: [LocationHistoryEntry] = []
    @Published public private(set) var routeHistory: [RouteHistoryEntry] = []

    private let storage: LocalStorageManager
    private let maxCount = 120

    public init(storage: LocalStorageManager) {
        self.storage = storage
        self.locationHistory = storage.load([LocationHistoryEntry].self, fileName: "location_history.json") ?? []
        self.routeHistory = storage.load([RouteHistoryEntry].self, fileName: "route_history.json") ?? []
    }

    public func recordLocation(_ entry: LocationHistoryEntry) {
        locationHistory.insert(entry, at: 0)
        if locationHistory.count > maxCount {
            locationHistory.removeLast(locationHistory.count - maxCount)
        }
        try? storage.save(locationHistory, fileName: "location_history.json")
    }

    public func recordRoute(_ entry: RouteHistoryEntry) {
        routeHistory.insert(entry, at: 0)
        if routeHistory.count > maxCount {
            routeHistory.removeLast(routeHistory.count - maxCount)
        }
        try? storage.save(routeHistory, fileName: "route_history.json")
    }

    public func clearAll() {
        locationHistory.removeAll()
        routeHistory.removeAll()
        try? storage.save(locationHistory, fileName: "location_history.json")
        try? storage.save(routeHistory, fileName: "route_history.json")
    }
}
