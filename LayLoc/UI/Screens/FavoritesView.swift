// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UniformTypeIdentifiers

public struct FavoritesView: View {
    public enum Segment: String, CaseIterable, Identifiable {
        case favorites
        case locationHistory
        case routeHistory

        public var id: String { rawValue }
    }

    @ObservedObject public var container: AppContainer
    @ObservedObject public var favoritesRepo: FavoritesRepository
    @ObservedObject public var historyRepo: HistoryRepository
    public let onJumpToMap: (FavoritePlace) -> Void

    @State private var segment: Segment = .favorites
    @State private var searchText = ""
    @State private var selectedGroup: String?
    @State private var editingPlace: FavoritePlace?
    @State private var showNewFavorite = false
    @State private var showBackupImporter = false
    @State private var backupShareURL: URL?

    public init(
        container: AppContainer,
        favoritesRepo: FavoritesRepository,
        historyRepo: HistoryRepository,
        onJumpToMap: @escaping (FavoritePlace) -> Void
    ) {
        self.container = container
        self.favoritesRepo = favoritesRepo
        self.historyRepo = historyRepo
        self.onJumpToMap = onJumpToMap
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $segment) {
                    Text(L10n.tr("favorites.segment.places")).tag(Segment.favorites)
                    Text(L10n.tr("favorites.segment.loc_history")).tag(Segment.locationHistory)
                    Text(L10n.tr("favorites.segment.route_history")).tag(Segment.routeHistory)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                switch segment {
                case .favorites:
                    favoritesList
                case .locationHistory:
                    locationHistoryList
                case .routeHistory:
                    routeHistoryList
                }
            }
            .navigationTitle(L10n.tr("tab.favorites"))
            .searchable(text: $searchText, prompt: L10n.tr("favorites.search_prompt"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showNewFavorite = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(L10n.tr("favorites.add"))

                    Menu {
                        Button(L10n.tr("favorites.backup_export")) { exportBackup() }
                        Button(L10n.tr("favorites.backup_import")) { showBackupImporter = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showNewFavorite) {
                FavoriteEditorSheet(place: nil, defaultTarget: container.coordinator.targetLocation) { place in
                    favoritesRepo.upsert(place)
                }
            }
            .sheet(item: $editingPlace) { place in
                FavoriteEditorSheet(place: place) { updated in
                    favoritesRepo.upsert(updated)
                }
            }
            .sheet(isPresented: $showBackupImporter) {
                DocumentImportSheet(contentTypes: [.json]) { url in
                    container.handleIncomingURL(url)
                }
            }
            .sheet(isPresented: Binding(
                get: { backupShareURL != nil },
                set: { if !$0 { backupShareURL = nil } }
            )) {
                if let backupShareURL {
                    ShareFileSheet(items: [backupShareURL])
                }
            }
        }
    }

    private var favoritesList: some View {
        List {
            if !favoritesRepo.availableGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button(L10n.tr("common.all")) { selectedGroup = nil }
                            .buttonStyle(.bordered)
                            .tint(selectedGroup == nil ? .accentColor : .secondary)
                        ForEach(favoritesRepo.availableGroups, id: \.self) { group in
                            Button(group) { selectedGroup = group }
                                .buttonStyle(.bordered)
                                .tint(selectedGroup == group ? .accentColor : .secondary)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            let filtered = favoritesRepo.search(query: searchText, group: selectedGroup)
            ForEach(filtered) { place in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(place.name).font(.headline)
                            Text(place.group)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.secondary.opacity(0.15), in: Capsule())
                        }
                        Text(String(format: "%.5f, %.5f · %.1fm", place.latitude, place.longitude, place.altitude))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let note = place.note {
                            Text(note).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(L10n.tr("common.use")) { onJumpToMap(place) }
                        .buttonStyle(.borderedProminent)
                        .font(.caption)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { favoritesRepo.delete(id: place.id) } label: {
                        Label(L10n.tr("common.delete"), systemImage: "trash")
                    }
                    Button { editingPlace = place } label: {
                        Label(L10n.tr("common.edit"), systemImage: "pencil")
                    }
                    .tint(.orange)
                }
            }
        }
    }

    private var locationHistoryList: some View {
        List(historyRepo.locationHistory) { item in
            HStack {
                VStack(alignment: .leading) {
                    Text(item.title).font(.subheadline.weight(.medium))
                    Text(String(format: "%.5f, %.5f · %@", item.latitude, item.longitude, item.engineID))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("common.use")) {
                    onJumpToMap(FavoritePlace(name: item.title, latitude: item.latitude, longitude: item.longitude, altitude: item.altitude))
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
    }

    private var routeHistoryList: some View {
        List(historyRepo.routeHistory) { item in
            VStack(alignment: .leading, spacing: 4) {
                Text(item.routeName).font(.subheadline.weight(.medium))
                Text("\(GeodesicMath.formatDistance(item.distanceMeters)) · \(item.playbackMode) · \(item.completed ? "Completed" : "Stopped")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func exportBackup() {
        let bundle = LayLocBackupBundle(
            favorites: favoritesRepo.items,
            locationHistory: historyRepo.locationHistory,
            routeHistory: historyRepo.routeHistory
        )
        guard let data = try? BackupManager.encodeBackup(bundle) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LayLoc_Backup.json")
        try? data.write(to: url, options: .atomic)
        backupShareURL = url
    }
}
