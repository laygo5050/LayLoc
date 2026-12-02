// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import UIKit

public struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject public var container: AppContainer

    @State private var urlText: String
    @State private var tokenText: String
    @State private var showManualFields: Bool = false
    @State private var isTesting: Bool = false

    public init(container: AppContainer) {
        self.container = container
        self._urlText = State(initialValue: container.bridgeEngine.bridgeEndpointURLString)
        self._tokenText = State(initialValue: container.bridgeEngine.bearerToken)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: container.isPaired ? "checkmark.circle.fill" : "link.circle.fill")
                            .font(.title2)
                            .foregroundStyle(container.isPaired ? .green : .orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.isPaired ? L10n.tr("pair.status.connected") : L10n.tr("pair.status.unpaired"))
                                .font(.headline)
                            Text(container.pairStatusMessage ?? container.bridgeEngine.bridgeEndpointURLString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(L10n.tr("pair.section.quick")) {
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isTesting)

                    Text(L10n.tr("pair.steps_guide"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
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
                            HStack {
                                if isTesting { ProgressView().controlSize(.small) }
                                Text(L10n.tr("pair.connect_verify"))
                            }
                        }
                        .disabled(isTesting)
                    }
                }

                if container.isPaired {
                    Section {
                        Button(L10n.tr("pair.unpair"), role: .destructive) {
                            container.clearPairing()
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
        }
    }
}
