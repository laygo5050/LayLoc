// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation
import SwiftUI

@MainActor
public final class AppContainer: ObservableObject {
    public let storage: LocalStorageManager
    public let logger: StructuredLogger
    public let permissionManager: PermissionManager
    public let credentialProvider: MFiCredentialProvider
    public let observer: CoreLocationObserver
    public let backgroundManager: BackgroundSessionManager
    public let favoritesRepository: FavoritesRepository
    public let historyRepository: HistoryRepository
    public let searchService: MapSearchService
    public let bridgeEngine: DeveloperHostBridgeEngine
    public let gpxEngine: CoreLocationGPXEngine
    public let mfiVirtualEngine: MFiVirtualAccessoryEngine
    public let externalMFiEngine: ExternalMFiMonitorEngine
    public let coordinator: LocationEngineCoordinator

    @Published public var savedRoutes: [SavedRoute] = []
    @Published public var selectedLanguage: AppLanguage {
        didSet {
            if selectedLanguage == .system {
                UserDefaults.standard.removeObject(forKey: L10n.languageDefaultsKey)
            } else {
                UserDefaults.standard.set(selectedLanguage.rawValue, forKey: L10n.languageDefaultsKey)
            }
        }
    }
    @Published public var selectedAppearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(selectedAppearance.rawValue, forKey: "layloc.appearance")
        }
    }

    public init() {
        let storage = LocalStorageManager()
        let logger = StructuredLogger()
        let permission = PermissionManager()
        let credProvider = MFiCredentialProvider()
        let observer = CoreLocationObserver()
        let bgManager = BackgroundSessionManager(storage: storage)
        let favRepo = FavoritesRepository(storage: storage)
        let histRepo = HistoryRepository(storage: storage)
        let search = MapSearchService()

        let bridge = DeveloperHostBridgeEngine()
        let gpx = CoreLocationGPXEngine()
        let mfiVirtual = MFiVirtualAccessoryEngine(credentialProvider: credProvider)
        let externalMFi = ExternalMFiMonitorEngine(observer: observer)

        let registry = LocationEngineRegistry(engines: [bridge, gpx, mfiVirtual, externalMFi])
        let coord = LocationEngineCoordinator(
            registry: registry,
            observer: observer,
            backgroundManager: bgManager,
            permissionManager: permission,
            logger: logger,
            historyRepository: histRepo
        )

        self.storage = storage
        self.logger = logger
        self.permissionManager = permission
        self.credentialProvider = credProvider
        self.observer = observer
        self.backgroundManager = bgManager
        self.favoritesRepository = favRepo
        self.historyRepository = histRepo
        self.searchService = search
        self.bridgeEngine = bridge
        self.gpxEngine = gpx
        self.mfiVirtualEngine = mfiVirtual
        self.externalMFiEngine = externalMFi
        self.coordinator = coord

        if let rawLang = UserDefaults.standard.string(forKey: L10n.languageDefaultsKey),
           let lang = AppLanguage(rawValue: rawLang) {
            self.selectedLanguage = lang
        } else {
            self.selectedLanguage = .system
        }

        if let rawApp = UserDefaults.standard.string(forKey: "layloc.appearance"),
           let app = AppAppearance(rawValue: rawApp) {
            self.selectedAppearance = app
        } else {
            self.selectedAppearance = .system
        }

        self.savedRoutes = storage.load([SavedRoute].self, fileName: "saved_routes.json") ?? []
        if let savedURL = UserDefaults.standard.string(forKey: "layloc.bridgeURL"), !savedURL.isEmpty {
            bridge.bridgeEndpointURLString = savedURL
        }
    }

    public func saveRoute(_ route: SavedRoute) {
        if let idx = savedRoutes.firstIndex(where: { $0.id == route.id }) {
            savedRoutes[idx] = route
        } else {
            savedRoutes.insert(route, at: 0)
        }
        try? storage.save(savedRoutes, fileName: "saved_routes.json")
    }

    public func deleteRoute(id: UUID) {
        savedRoutes.removeAll { $0.id == id }
        try? storage.save(savedRoutes, fileName: "saved_routes.json")
    }

    public func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "layloc" {
            handleDeepLink(url)
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }

        if url.pathExtension.lowercased() == "gpx" || url.pathExtension.lowercased() == "xml" {
            if let route = try? GPXCodec.parse(data: data) {
                saveRoute(route)
                logger.log(.info, category: "Import", "Imported GPX route '\(route.name)' (\(route.points.count) pts).")
            }
        } else if url.pathExtension.lowercased() == "json",
                  let bundle = try? BackupManager.decodeBackup(from: data) {
            let added = favoritesRepository.mergeImported(bundle.favorites)
            logger.log(.info, category: "Import", "Restored backup: merged \(added) new favorites.")
        }
    }

    private func handleDeepLink(_ url: URL) {
        let host = url.host?.lowercased() ?? ""
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        if host == "stop" {
            Task { await coordinator.stopAndRestoreRealLocation() }
        } else if host == "start" {
            if let latStr = queryItems.first(where: { $0.name == "lat" })?.value,
               let lonStr = queryItems.first(where: { $0.name == "lon" })?.value,
               let lat = Double(latStr),
               let lon = Double(lonStr) {
                let alt = queryItems.first(where: { $0.name == "alt" }).flatMap { Double($0.value ?? "") }
                coordinator.setTargetCoordinate(latitude: lat, longitude: lon, altitude: alt)
            }
            Task { await coordinator.startFixedSimulation() }
        }
    }
}
