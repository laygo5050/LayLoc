// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public struct FavoriteEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var group: String
    @State private var note: String
    @State private var latText: String
    @State private var lonText: String
    @State private var altText: String

    private let existingID: UUID?
    public let onSave: (FavoritePlace) -> Void

    public init(place: FavoritePlace?, defaultTarget: SimulatedTargetLocation? = nil, onSave: @escaping (FavoritePlace) -> Void) {
        self.existingID = place?.id
        let lat = place?.latitude ?? defaultTarget?.latitude ?? 31.2304
        let lon = place?.longitude ?? defaultTarget?.longitude ?? 121.4737
        let alt = place?.altitude ?? defaultTarget?.altitude ?? 10.0
        self._name = State(initialValue: place?.name ?? "")
        self._group = State(initialValue: place?.group ?? "Default")
        self._note = State(initialValue: place?.note ?? "")
        self._latText = State(initialValue: String(format: "%.6f", lat))
        self._lonText = State(initialValue: String(format: "%.6f", lon))
        self._altText = State(initialValue: String(format: "%.1f", alt))
        self.onSave = onSave
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(L10n.tr("favorites.editor.details")) {
                    TextField(L10n.tr("favorites.editor.name"), text: $name)
                    TextField(L10n.tr("favorites.editor.group"), text: $group)
                    TextField(L10n.tr("favorites.editor.note"), text: $note)
                }
                Section(L10n.tr("coord.section.values")) {
                    TextField(L10n.tr("coord.latitude"), text: $latText).keyboardType(.numbersAndPunctuation)
                    TextField(L10n.tr("coord.longitude"), text: $lonText).keyboardType(.numbersAndPunctuation)
                    TextField(L10n.tr("coord.altitude"), text: $altText).keyboardType(.numbersAndPunctuation)
                }
            }
            .navigationTitle(existingID == nil ? L10n.tr("favorites.add") : L10n.tr("favorites.edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.save")) {
                        let lat = Double(latText) ?? 31.2304
                        let lon = Double(lonText) ?? 121.4737
                        let alt = Double(altText) ?? 10.0
                        let place = FavoritePlace(
                            id: existingID ?? UUID(),
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Pinned Place" : name,
                            group: group,
                            note: note,
                            latitude: min(90, max(-90, lat)),
                            longitude: min(180, max(-180, lon)),
                            altitude: min(50_000, max(-500, alt))
                        )
                        onSave(place)
                        dismiss()
                    }
                }
            }
        }
    }
}
