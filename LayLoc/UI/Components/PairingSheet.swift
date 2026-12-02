// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UniformTypeIdentifiers

public struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject public var container: AppContainer

    @State private var tunnelHostText: String
    @State private var showPairingImporter: Bool = false
    @State private var showRemoveConfirm: Bool = false
    @State private var showAdvancedHost: Bool = false
    @State private var isTesting: Bool = false
    @State private var lastProbePassed: Bool? = nil

    public init(container: AppContainer) {
        self.container = container
        self._tunnelHostText = State(initialValue: container.localTunnelEngine.tunnelHostIP)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: container.hasLocalPairingFile ? "checkmark.shield.fill" : "doc.badge.plus")
                            .font(.title2)
                            .foregroundStyle(container.hasLocalPairingFile ? .green : .orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.hasLocalPairingFile ? L10n.tr("pair.local.connected") : L10n.tr("pair.local.missing"))
                                .font(.headline)
                            if let summary = container.localPairingSummary, !summary.isEmpty {
                                Text(summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(L10n.tr("pair.local.step1_title")) {
                    Text(L10n.tr("pair.local.step1_desc"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        showPairingImporter = true
                    } label: {
                        Label(
                            L10n.tr(container.hasLocalPairingFile ? "pair.local.reimport_button" : "pair.local.import_button"),
                            systemImage: "folder.badge.plus"
                        )
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isTesting)
                    .accessibilityIdentifier("pair.import_button")

                    if container.hasLocalPairingFile {
                        Button(L10n.tr("pair.local.remove_button"), role: .destructive) {
                            showRemoveConfirm = true
                        }
                        .disabled(isTesting)
                        .confirmationDialog(
                            L10n.tr("pair.local.remove_button"),
                            isPresented: $showRemoveConfirm,
                            titleVisibility: .visible
                        ) {
                            Button(L10n.tr("pair.local.remove_button"), role: .destructive) {
                                container.removeLocalPairingFile()
                                lastProbePassed = nil
                            }
                            Button(L10n.tr("common.cancel"), role: .cancel) {}
                        }
                    }
                }

                Section(L10n.tr("pair.local.step2_title")) {
                    Text(L10n.tr("pair.local.step2_desc"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        Task {
                            isTesting = true
                            defer { isTesting = false }
                            container.updateLocalTunnelHostIP(tunnelHostText)
                            let ok = await container.probeLocalTunnel()
                            lastProbePassed = ok
                            if ok {
                                container.coordinator.selectedEngineKind = .localTunnelDVT
                                dismiss()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isTesting {
                                ProgressView().controlSize(.small)
                            }
                            Label(L10n.tr("pair.local.probe_button"), systemImage: "bolt.horizontal.circle")
                        }
                    }
                    .disabled(isTesting || !container.hasLocalPairingFile)
                    .accessibilityIdentifier("pair.test_vpn_button")

                    if let passed = lastProbePassed {
                        HStack(spacing: 8) {
                            Image(systemName: passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(passed ? .green : .orange)
                            Text(container.localPairingSummary ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    DisclosureGroup(L10n.tr("pair.local.advanced_host"), isExpanded: $showAdvancedHost) {
                        TextField("10.7.0.1", text: $tunnelHostText)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: tunnelHostText) { newValue in
                                container.updateLocalTunnelHostIP(newValue)
                            }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(L10n.tr("pair.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.close")) { dismiss() }
                        .accessibilityIdentifier("pair.close_button")
                }
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [.item]
            ) { result in
                if case .success(let fileURL) = result {
                    Task {
                        isTesting = true
                        defer { isTesting = false }
                        let ok = await container.importLocalPairingFile(at: fileURL, hostIP: tunnelHostText)
                        lastProbePassed = ok ? nil : false
                    }
                }
            }
        }
    }
}
