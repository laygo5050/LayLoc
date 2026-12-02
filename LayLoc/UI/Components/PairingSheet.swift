// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject public var container: AppContainer
    @StateObject private var discovery = BridgeDiscoveryService()

    @State private var tunnelHostText: String
    @State private var urlText: String
    @State private var tokenText: String
    @State private var showPCFallback: Bool = false
    @State private var showManualFields: Bool = false
    @State private var showQRScanner: Bool = false
    @State private var showPairingImporter: Bool = false
    @State private var isTesting: Bool = false

    public init(container: AppContainer) {
        self.container = container
        self._tunnelHostText = State(initialValue: container.localTunnelEngine.tunnelHostIP)
        self._urlText = State(initialValue: container.bridgeEngine.bridgeEndpointURLString)
        self._tokenText = State(initialValue: container.bridgeEngine.bearerToken)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(L10n.tr("pair.local.section_title")) {
                    HStack(spacing: 12) {
                        Image(systemName: container.hasLocalPairingFile ? "checkmark.shield.fill" : "doc.badge.plus")
                            .font(.title2)
                            .foregroundStyle(container.hasLocalPairingFile ? .green : .orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.hasLocalPairingFile ? L10n.tr("pair.local.connected") : L10n.tr("pair.local.missing"))
                                .font(.headline)
                            if let summary = container.localPairingSummary {
                                Text(summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Button {
                        showPairingImporter = true
                    } label: {
                        Label(L10n.tr("pair.local.import_button"), systemImage: "folder.badge.plus")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isTesting)

                    if container.hasLocalPairingFile {
                        Button {
                            Task {
                                isTesting = true
                                defer { isTesting = false }
                                let cleanIP = tunnelHostText.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !cleanIP.isEmpty {
                                    container.localTunnelEngine.tunnelHostIP = cleanIP
                                }
                                let ok = await container.probeLocalTunnel()
                                if ok {
                                    container.coordinator.selectedEngineKind = .localTunnelDVT
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack {
                                if isTesting { ProgressView().controlSize(.small) }
                                Label(L10n.tr("pair.local.probe_button"), systemImage: "bolt.horizontal.circle")
                            }
                        }
                        .disabled(isTesting)

                        TextField(L10n.tr("pair.local.host_label"), text: $tunnelHostText)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)

                        Button(L10n.tr("pair.local.remove_button"), role: .destructive) {
                            container.removeLocalPairingFile()
                        }
                    }

                    Text(L10n.tr("pair.local.guide"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    DisclosureGroup(L10n.tr("pair.local.pc_fallback"), isExpanded: $showPCFallback) {
                        HStack(spacing: 12) {
                            Image(systemName: container.isPaired ? "checkmark.circle.fill" : "link.circle.fill")
                                .foregroundStyle(container.isPaired ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(container.isPaired ? L10n.tr("pair.status.connected") : L10n.tr("pair.status.unpaired"))
                                    .font(.subheadline.weight(.semibold))
                                Text(container.pairStatusMessage ?? container.bridgeEngine.bridgeEndpointURLString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if discovery.hosts.isEmpty {
                            HStack(spacing: 10) {
                                if discovery.isScanning {
                                    ProgressView().controlSize(.small)
                                    Text(L10n.tr("pair.discovery.scanning"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(L10n.tr("pair.discovery.empty"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.tr("pair.discovery.rescan")) {
                                    discovery.startScanning()
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(isTesting)
                            }
                        } else {
                            ForEach(discovery.hosts) { host in
                                Button {
                                    Task {
                                        isTesting = true
                                        defer { isTesting = false }
                                        let ok = await container.pairWithDiscoveredHost(baseURL: host.baseURL)
                                        if ok { dismiss() }
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "desktopcomputer")
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(host.hostName).font(.subheadline.weight(.semibold))
                                            Text(host.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(L10n.tr("pair.discovery.connect"))
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                                .disabled(isTesting)
                            }
                        }

                        Button {
                            showQRScanner = true
                        } label: {
                            Label(L10n.tr("pair.scan_qr_button"), systemImage: "qrcode.viewfinder")
                        }
                        .disabled(isTesting)

                        Button {
                            Task {
                                isTesting = true
                                defer { isTesting = false }
                                let clip = UIPasteboard.general.string ?? ""
                                let ok = await container.applyPairingLink(clip)
                                if ok { dismiss() }
                            }
                        } label: {
                            Label(L10n.tr("pair.paste_button"), systemImage: "doc.on.clipboard")
                        }
                        .disabled(isTesting)

                        DisclosureGroup(L10n.tr("pair.manual_disclosure"), isExpanded: $showManualFields) {
                            TextField("http://192.168.x.x:18492", text: $urlText)
                                .textInputAutocapitalization(.never)
                                .keyboardType(.URL)
                            SecureField(L10n.tr("settings.bridge_token"), text: $tokenText)

                            Button {
                                Task {
                                    isTesting = true
                                    defer { isTesting = false }
                                    let ok = await container.saveManualBridge(url: urlText, token: tokenText)
                                    if ok { dismiss() }
                                }
                            } label: {
                                Text(L10n.tr("pair.connect_verify"))
                            }
                            .disabled(isTesting)
                        }

                        if container.isPaired {
                            Button(L10n.tr("pair.unpair"), role: .destructive) {
                                container.clearPairing()
                            }
                        }
                    }
                }
            }
            .navigationTitle(L10n.tr("pair.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.close")) { dismiss() }
                }
            }
            .onChange(of: showPCFallback) { expanded in
                if expanded {
                    discovery.startScanning()
                } else {
                    discovery.stopScanning()
                }
            }
            .onDisappear {
                discovery.stopScanning()
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [.data, .propertyList, .xml]
            ) { result in
                if case .success(let fileURL) = result {
                    Task {
                        isTesting = true
                        defer { isTesting = false }
                        _ = await container.importLocalPairingFile(at: fileURL, hostIP: tunnelHostText)
                    }
                }
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { code in
                    Task {
                        isTesting = true
                        defer { isTesting = false }
                        let ok = await container.applyPairingLink(code)
                        if ok { dismiss() }
                    }
                }
            }
        }
    }
}
