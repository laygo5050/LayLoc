// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public struct CoordinateInputSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var latText: String
    @State private var lonText: String
    @State private var altText: String
    @State private var inputIsGCJ02: Bool = false
    @State private var validationError: String?

    public let onApply: (Double, Double, Double, Bool) -> Void

    public init(initial: SimulatedTargetLocation, onApply: @escaping (Double, Double, Double, Bool) -> Void) {
        self._latText = State(initialValue: String(format: "%.6f", initial.latitude))
        self._lonText = State(initialValue: String(format: "%.6f", initial.longitude))
        self._altText = State(initialValue: String(format: "%.1f", initial.altitude))
        self.onApply = onApply
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(L10n.tr("coord.section.values")) {
                    TextField(L10n.tr("coord.latitude"), text: $latText)
                        .keyboardType(.numbersAndPunctuation)
                    TextField(L10n.tr("coord.longitude"), text: $lonText)
                        .keyboardType(.numbersAndPunctuation)
                    TextField(L10n.tr("coord.altitude"), text: $altText)
                        .keyboardType(.numbersAndPunctuation)
                    Toggle(L10n.tr("coord.input_is_gcj02"), isOn: $inputIsGCJ02)
                }

                if let validationError {
                    Section {
                        Text(validationError)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(L10n.tr("coord.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.apply")) {
                        guard let lat = Double(latText.trimmingCharacters(in: .whitespaces)),
                              let lon = Double(lonText.trimmingCharacters(in: .whitespaces)),
                              (-90.0...90.0).contains(lat),
                              (-180.0...180.0).contains(lon) else {
                            validationError = L10n.tr("coord.invalid_error")
                            return
                        }
                        let alt = Double(altText.trimmingCharacters(in: .whitespaces)) ?? 10.0
                        onApply(lat, lon, min(50_000, max(-500, alt)), inputIsGCJ02)
                        dismiss()
                    }
                }
            }
        }
    }
}
