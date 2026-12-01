// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Foundation

public struct FavoritePlace: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var subtitle: String?
    public var group: String
    public var note: String?
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        subtitle: String? = nil,
        group: String = "Default",
        note: String? = nil,
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        let cleanGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        self.group = cleanGroup.isEmpty ? "Default" : cleanGroup
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (cleanNote?.isEmpty == false) ? cleanNote : nil
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.createdAt = createdAt
    }
}

@MainActor
public final class FavoritesRepository: ObservableObject {
    @Published public private(set) var items: [FavoritePlace] = []
    private let storage: LocalStorageManager
    private let fileName = "favorites.json"

    public init(storage: LocalStorageManager) {
        self.storage = storage
        self.items = storage.load([FavoritePlace].self, fileName: fileName) ?? []
    }

    public var availableGroups: [String] {
        Array(Set(items.map(\.group))).sorted()
    }

    public func upsert(_ place: FavoritePlace) {
        if let idx = items.firstIndex(where: { $0.id == place.id }) {
            items[idx] = place
        } else {
            items.insert(place, at: 0)
        }
        persist()
    }

    public func delete(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    public func search(query: String, group: String? = nil) -> [FavoritePlace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            if let group, !group.isEmpty, item.group != group {
                return false
            }
            if q.isEmpty { return true }
            return item.name.lowercased().contains(q)
                || (item.subtitle?.lowercased().contains(q) ?? false)
                || (item.note?.lowercased().contains(q) ?? false)
                || item.group.lowercased().contains(q)
        }
    }

    public func mergeImported(_ imported: [FavoritePlace]) -> Int {
        var existingIDs = Set(items.map(\.id))
        var added = 0
        for item in imported where !existingIDs.contains(item.id) {
            items.append(item)
            existingIDs.insert(item.id)
            added += 1
        }
        if added > 0 { persist() }
        return added
    }

    private func persist() {
        try? storage.save(items, fileName: fileName)
    }
}
