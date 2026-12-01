// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public struct LayLocBackupBundle: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var favorites: [FavoritePlace]
    public var locationHistory: [LocationHistoryEntry]
    public var routeHistory: [RouteHistoryEntry]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        favorites: [FavoritePlace],
        locationHistory: [LocationHistoryEntry],
        routeHistory: [RouteHistoryEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.favorites = favorites
        self.locationHistory = locationHistory
        self.routeHistory = routeHistory
    }
}

public enum BackupManager {
    public static func encodeBackup(_ bundle: LayLocBackupBundle) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(bundle)
    }

    public static func decodeBackup(from data: Data) throws -> LayLocBackupBundle {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(LayLocBackupBundle.self, from: data)
    }
}
