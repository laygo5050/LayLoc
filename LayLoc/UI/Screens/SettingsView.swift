// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    @ObservedObject public var container: AppContainer
    @ObservedObject public var coordinator: LocationEngineCoordinator
    @ObservedObject public var permissionManager: PermissionManager
    public let onJumpToMap: (FavoritePlace) -> Void

    @State private var showPairingSheet = false
    @State private var bridgeTestMessage: String?

    public init(
        container: AppContainer,
        coordinator: LocationEngineCoordinator,
        permissionManager: PermissionManager,
        onJumpToMap: @escaping (FavoritePlace) -> Void
    ) {
        self.container = container
        self.coordinator = coordinator
        self.permissionManager = permissionManager
        self.onJumpToMap = onJumpToMap
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(L10n.tr("settings.section.pairing")) {
                    HStack(spacing: 12) {
                        Image(systemName: container.isPaired ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(container.isPaired ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(container.isPaired ? L10n.tr("pair.status.connected") : L10n.tr("pair.status.unpaired"))
                                .font(.headline)
                            Text(container.bridgeEngine.bridgeEndpointURLString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        showPairingSheet = true
                    } label: {
                        Label(L10n.tr("settings.pair_or_switch"), systemImage: "qrcode.viewfinder")
                    }

                    Button(L10n.tr("settings.bridge_test")) {
                        Task {
                            let rep = await container.bridgeEngine.runSelfTest()
                            container.isPaired = rep.passed
                            bridgeTestMessage = rep.summary
                        }
                    }
                    if let bridgeTestMessage {
                        Text(bridgeTestMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    NavigationLink {
                        FavoritesView(
                            container: container,
                            favoritesRepo: container.favoritesRepository,
                            historyRepo: container.historyRepository,
                            onJumpToMap: onJumpToMap
                        )
                    } label: {
                        Label(L10n.tr("settings.favorites_and_history"), systemImage: "star.circle")
                    }

                    NavigationLink {
                        AdvancedSettingsView(
                            container: container,
                            coordinator: coordinator,
                            permissionManager: permissionManager
                        )
                    } label: {
                        Label(L10n.tr("settings.advanced_and_diagnostics"), systemImage: "wrench.and.screwdriver")
                    }
                }

                Section(L10n.tr("settings.section.preferences")) {
                    Picker(L10n.tr("settings.language"), selection: $container.selectedLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    Picker(L10n.tr("settings.appearance"), selection: $container.selectedAppearance) {
                        ForEach(AppAppearance.allCases) { app in
                            Text(L10n.tr(app.localizationKey)).tag(app)
                        }
                    }
                }

                Section(L10n.tr("settings.section.privacy_license")) {
                    Text(L10n.tr("settings.privacy_statement"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(L10n.tr("tab.settings"))
            .sheet(isPresented: $showPairingSheet) {
                PairingSheet(container: container)
            }
        }
    }
}

public struct AdvancedSettingsView: View {
    @ObservedObject public var container: AppContainer
    @ObservedObject public var coordinator: LocationEngineCoordinator
    @ObservedObject public var permissionManager: PermissionManager

    @State private var pendingCertData: Data?
    @State private var mfiImportMessage: String?
    @State private var pickingCert = false
    @State private var pickingKey = false

    public var body: some View {
        Form {
            Section(L10n.tr("settings.section.engine")) {
                Picker(L10n.tr("settings.active_engine"), selection: $coordinator.selectedEngineKind) {
                    ForEach(EngineKind.allCases) { kind in
                        Text(container.coordinator.registry.engine(for: kind)?.displayName ?? kind.rawValue)
                            .tag(kind)
                    }
                }

                if let eng = coordinator.activeEngine {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.tr(eng.capabilities.summaryKey))
                            .font(.caption)
                        Text("\(L10n.tr("settings.source_flag")): \(eng.capabilities.reportedSourceLabel)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        Text(L10n.tr(eng.capabilities.limitationsKey))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section {
                NavigationLink {
                    DiagnosticsView(coordinator: coordinator, logger: container.logger)
                } label: {
                    Label(L10n.tr("tab.diagnostics"), systemImage: "waveform.path.ecg")
                }
            }

            Section(L10n.tr("settings.section.map_background")) {
                Toggle(L10n.tr("settings.gcj02_toggle"), isOn: $coordinator.useGCJ02DisplayConversion)
                Toggle(L10n.tr("settings.hide_bg_indicator"), isOn: $coordinator.hideBackgroundIndicatorWhenAlways)
                HStack {
                    Text(L10n.tr("settings.low_power_mode"))
                    Spacer()
                    Text(permissionManager.isLowPowerModeEnabled ? "ON" : "OFF")
                        .foregroundStyle(permissionManager.isLowPowerModeEnabled ? .orange : .secondary)
                }
            }

            Section(L10n.tr("settings.section.mfi")) {
                if let meta = container.credentialProvider.currentMetadata() {
                    Text("\(L10n.tr("settings.mfi_loaded")): \(meta.subjectSummary) (\(meta.certificateCount))")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Button(L10n.tr("settings.mfi_clear"), role: .destructive) {
                        try? container.credentialProvider.clearCredentials()
                        mfiImportMessage = L10n.tr("settings.mfi_cleared")
                    }
                } else {
                    Text(L10n.tr("settings.mfi_empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(L10n.tr("settings.mfi_import_cert")) { pickingCert = true }
                Button(L10n.tr("settings.mfi_import_key")) { pickingKey = true }
                    .disabled(pendingCertData == nil)

                if let mfiImportMessage {
                    Text(mfiImportMessage).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section(L10n.tr("settings.section.privacy_license")) {
                Text("License: GNU AGPL-3.0-only · Derived from Reukix/Reloc")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L10n.tr("settings.advanced_and_diagnostics"))
        .sheet(isPresented: $pickingCert) {
            DocumentImportSheet(contentTypes: [.data]) { url in
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    pendingCertData = data
                    mfiImportMessage = L10n.tr("settings.mfi_cert_staged")
                }
            }
        }
        .sheet(isPresented: $pickingKey) {
            DocumentImportSheet(contentTypes: [.data]) { url in
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard let cert = pendingCertData, let key = try? Data(contentsOf: url) else { return }
                do {
                    let meta = try container.credentialProvider.importCredentials(certificateData: cert, privateKeyData: key)
                    pendingCertData = nil
                    mfiImportMessage = "\(meta.subjectSummary) (\(meta.certificateCount) certs)"
                } catch {
                    mfiImportMessage = error.localizedDescription
                }
            }
        }
    }
}
