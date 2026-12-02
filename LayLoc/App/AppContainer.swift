// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Foundation
import SwiftUI

@MainActor
public final class AppContainer: ObservableObject {
    private static let bridgeURLKey = "layloc.bridgeURL"
    private static let bridgeTokenAccount = "bridge.bearer.token"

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
    private let vault = KeychainVault()

    @Published public var savedRoutes: [SavedRoute] = []
    @Published public var isPaired: Bool = false
    @Published public var isBridgeDeviceAttached: Bool = false
    @Published public var pairStatusMessage: String?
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
        if let savedURL = UserDefaults.standard.string(forKey: Self.bridgeURLKey), !savedURL.isEmpty {
            bridge.bridgeEndpointURLString = savedURL
        }
        if let tokenData = try? vault.load(account: Self.bridgeTokenAccount),
           let token = String(data: tokenData, encoding: .utf8),
           !token.isEmpty {
            bridge.bearerToken = token
            self.isPaired = !bridge.bridgeEndpointURLString.isEmpty
        }
    }

    public func applyPairingLink(_ raw: String) async -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let extracted = Self.extractFirstMatch(pattern: #"layloc://pair\?[^\s"<>]+"#, in: trimmed),
           let url = URL(string: extracted),
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let items = comps.queryItems ?? []
            if let bridgeURL = items.first(where: { $0.name == "url" })?.value,
               let token = items.first(where: { $0.name == "token" })?.value {
                return await saveManualBridge(url: bridgeURL, token: token)
            }
        }

        if let httpExtracted = Self.extractFirstMatch(pattern: #"https?://[^\s"<>]+"#, in: trimmed),
           let baseURL = URL(string: httpExtracted),
           PrivacyGuard.isAuthorizedBridgeURL(baseURL) {
            return await pairWithDiscoveredHost(baseURL: baseURL)
        }

        pairStatusMessage = L10n.tr("pair.error.invalid_link")
        return false
    }

    public func pairWithDiscoveredHost(baseURL: URL) async -> Bool {
        guard PrivacyGuard.isAuthorizedBridgeURL(baseURL) else {
            pairStatusMessage = L10n.tr("pair.error.invalid_url")
            isPaired = false
            return false
        }
        do {
            let claim = try await DeveloperBridgeClient().claimPairingToken(baseURL: baseURL)
            return await saveManualBridge(url: baseURL.absoluteString, token: claim.token)
        } catch {
            isPaired = false
            isBridgeDeviceAttached = false
            pairStatusMessage = error.localizedDescription
            logger.log(.warning, category: "Pairing", "One-tap pairing failed for \(baseURL.absoluteString): \(error.localizedDescription)")
            return false
        }
    }

    public func saveManualBridge(url rawURL: String, token rawToken: String) async -> Bool {
        let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: cleanURL), PrivacyGuard.isAuthorizedBridgeURL(parsed) else {
            pairStatusMessage = L10n.tr("pair.error.invalid_url")
            isPaired = false
            isBridgeDeviceAttached = false
            return false
        }
        guard !cleanToken.isEmpty else {
            pairStatusMessage = L10n.tr("pair.error.missing_token")
            isPaired = false
            isBridgeDeviceAttached = false
            return false
        }

        bridgeEngine.bridgeEndpointURLString = cleanURL
        bridgeEngine.bearerToken = cleanToken
        UserDefaults.standard.set(cleanURL, forKey: Self.bridgeURLKey)
        try? vault.save(data: Data(cleanToken.utf8), account: Self.bridgeTokenAccount)
        coordinator.selectedEngineKind = .developerHostBridge

        let check = await bridgeEngine.verifyBridgeConnection()
        isPaired = check.paired
        isBridgeDeviceAttached = check.deviceAttached
        pairStatusMessage = check.summary
        logger.log(check.paired ? .info : .warning, category: "Pairing", "Bridge pair check: \(check.summary)")
        return check.paired
    }

    public func clearPairing() {
        bridgeEngine.bearerToken = ""
        try? vault.delete(account: Self.bridgeTokenAccount)
        isPaired = false
        isBridgeDeviceAttached = false
        pairStatusMessage = nil
    }

    private static func extractFirstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[swiftRange])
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

        if host == "pair" {
            Task { _ = await applyPairingLink(url.absoluteString) }
        } else if host == "stop" {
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
