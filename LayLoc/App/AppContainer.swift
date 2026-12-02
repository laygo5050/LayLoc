// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Foundation
import SwiftUI

@MainActor
public final class AppContainer: ObservableObject {
    public static weak var shared: AppContainer?
    private static let bridgeURLKey = "layloc.bridgeURL"
    private static let bridgeTokenAccount = "bridge.bearer.token"
    private static let localTunnelHostIPKey = "layloc.localTunnelHostIP"
    private static let localPairingAccount = "local.device.pairing.record"

    public let storage: LocalStorageManager
    public let logger: StructuredLogger
    public let permissionManager: PermissionManager
    public let credentialProvider: MFiCredentialProvider
    public let observer: CoreLocationObserver
    public let backgroundManager: BackgroundSessionManager
    public let favoritesRepository: FavoritesRepository
    public let historyRepository: HistoryRepository
    public let searchService: MapSearchService
    public let localTunnelEngine: LocalTunnelDVTEngine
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
    @Published public var hasLocalPairingFile: Bool = false
    @Published public var localPairingSummary: String?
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

        let localTunnel = LocalTunnelDVTEngine()
        let bridge = DeveloperHostBridgeEngine()
        let gpx = CoreLocationGPXEngine()
        let mfiVirtual = MFiVirtualAccessoryEngine(credentialProvider: credProvider)
        let externalMFi = ExternalMFiMonitorEngine(observer: observer)

        let registry = LocationEngineRegistry(engines: [localTunnel, bridge, gpx, mfiVirtual, externalMFi])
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
        self.localTunnelEngine = localTunnel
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

        if let savedHostIP = UserDefaults.standard.string(forKey: Self.localTunnelHostIPKey), !savedHostIP.isEmpty {
            localTunnel.tunnelHostIP = savedHostIP
        }
        if let pairingData = try? vault.load(account: Self.localPairingAccount), !pairingData.isEmpty {
            let validation = LocalTunnelDVTEngine.validatePairingRecord(pairingData)
            if validation.ok {
                localTunnel.pairingRecordData = pairingData
                self.hasLocalPairingFile = true
                self.localPairingSummary = Self.formatLocalPairingSummary(validation)
            }
        }
        Self.shared = self
    }

    private static func formatLocalPairingSummary(_ validation: PairingValidationResult) -> String {
        switch validation.mode {
        case "remote_pairing":
            if let id = validation.identifier, !id.isEmpty {
                return "Remote Pairing (iOS 26.4+/27) · \(id)"
            }
            return "Remote Pairing (iOS 26.4+/27)"
        case "dual":
            if let udid = validation.udid, !udid.isEmpty {
                return "Dual (RPPairing + Lockdown) · \(udid)"
            }
            return "Dual (RPPairing + Lockdown)"
        default:
            if let udid = validation.udid, !udid.isEmpty {
                return "UDID: \(udid)"
            }
            return L10n.tr("pair.local.connected")
        }
    }

    public func updateLocalTunnelHostIP(_ raw: String) {
        let cleanHost = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return }
        localTunnelEngine.tunnelHostIP = cleanHost
        UserDefaults.standard.set(cleanHost, forKey: Self.localTunnelHostIPKey)
    }

    public func importLocalPairingData(_ data: Data, hostIP: String? = nil) async -> Bool {
        let validation = LocalTunnelDVTEngine.validatePairingRecord(data)
        guard validation.ok else {
            hasLocalPairingFile = false
            localPairingSummary = validation.error ?? L10n.tr("pair.local.error.invalid_file")
            return false
        }
        if let hostIP {
            updateLocalTunnelHostIP(hostIP)
        }
        localTunnelEngine.pairingRecordData = data
        try? vault.save(data: data, account: Self.localPairingAccount)
        coordinator.selectedEngineKind = .localTunnelDVT
        hasLocalPairingFile = true
        localPairingSummary = Self.formatLocalPairingSummary(validation)
        logger.log(.info, category: "Pairing", "Imported local device pairing file (\(data.count) bytes).")
        _ = await probeLocalTunnel()
        return true
    }

    public func importLocalPairingFile(at url: URL, hostIP: String? = nil) async -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            localPairingSummary = L10n.tr("pair.local.error.invalid_file")
            return false
        }
        return await importLocalPairingData(data, hostIP: hostIP)
    }

    public func probeLocalTunnel() async -> Bool {
        let report = await localTunnelEngine.runSelfTest()
        localPairingSummary = report.summary
        logger.log(report.passed ? .info : .warning, category: "LocalTunnel", "Probe result: \(report.summary)")
        return report.passed
    }

    public func removeLocalPairingFile() {
        localTunnelEngine.pairingRecordData = nil
        try? vault.delete(account: Self.localPairingAccount)
        hasLocalPairingFile = false
        localPairingSummary = nil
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

        let ext = url.pathExtension.lowercased()
        if ext == "mobiledevicepairing" || ext == "mobilepair" || ext == "rppairing" || ext == "plist" {
            Task { _ = await importLocalPairingData(data) }
        } else if ext == "gpx" || ext == "xml" {
            if let route = try? GPXCodec.parse(data: data) {
                saveRoute(route)
                logger.log(.info, category: "Import", "Imported GPX route '\(route.name)' (\(route.points.count) pts).")
            }
        } else if ext == "json",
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
                let title = queryItems.first(where: { $0.name == "title" })?.value
                coordinator.setTargetCoordinate(latitude: lat, longitude: lon, altitude: alt, title: title)
            }
            Task { await coordinator.startFixedSimulation() }
        }
    }
}
