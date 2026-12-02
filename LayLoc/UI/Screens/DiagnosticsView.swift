// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public struct DiagnosticsView: View {
    @ObservedObject public var coordinator: LocationEngineCoordinator
    @ObservedObject public var logger: StructuredLogger

    @State private var levelFilter: DiagnosticLogLevel?
    @State private var exportURL: URL?

    public init(coordinator: LocationEngineCoordinator, logger: StructuredLogger) {
        self.coordinator = coordinator
        self.logger = logger
    }

    private var snap: DiagnosticSnapshot {
        coordinator.diagnosticSnapshot
    }

    public var body: some View {
        NavigationStack {
            List {
                Section(L10n.tr("diag.section.environment")) {
                    row(L10n.tr("diag.app_version"), snap.appVersion)
                    row(L10n.tr("diag.ios_version"), snap.iosVersion)
                    row(L10n.tr("diag.device_model"), snap.deviceModel)
                    row(L10n.tr("diag.permission"), "\(snap.permissionStatus) (\(snap.accuracyStatus))")
                    row(L10n.tr("diag.engine"), "\(snap.engineDisplayName) · \(snap.engineState)")
                }

                Section(L10n.tr("diag.section.telemetry")) {
                    row(L10n.tr("diag.simulated_coord"), snap.simulatedCoordinateText)
                    row(L10n.tr("diag.measured_coord"), snap.measuredCoordinateText)
                    row(
                        L10n.tr("diag.accuracy"),
                        coordinator.measuredLocation.map {
                            String(format: "±%.1f m", max(0, $0.horizontalAccuracy))
                        } ?? "—"
                    )
                    row(
                        L10n.tr("diag.speed_heading"),
                        coordinator.measuredLocation.map {
                            String(format: "%.1f m/s · %.0f°", $0.speedMps, $0.courseDegrees)
                        } ?? "—"
                    )
                    row(L10n.tr("diag.system_source"), snap.systemSourceLabel)
                    row(
                        L10n.tr("diag.error_delta"),
                        snap.errorDeltaMeters.map { GeodesicMath.formatDistance($0) } ?? "—"
                    )
                    row(
                        L10n.tr("diag.last_update"),
                        snap.lastLocationUpdateAt?.formatted(date: .omitted, time: .standard) ?? "—"
                    )
                    row(
                        L10n.tr("diag.session_runtime"),
                        String(format: "%.0f s", snap.sessionUptimeSeconds)
                    )
                    row(L10n.tr("diag.comms_status"), snap.communicationStatus)
                }

                if let err = snap.latestError {
                    Section(L10n.tr("diag.section.error_advisor")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("[\(err.code)] \(err.title)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                            Text(err.detail).font(.caption)
                            Text(L10n.tr("diag.probable_causes")).font(.caption.weight(.semibold))
                            ForEach(err.probableCauses, id: \.self) { cause in
                                Text("• \(cause)").font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(L10n.tr("diag.remediation")).font(.caption.weight(.semibold))
                            ForEach(err.remediationSteps, id: \.self) { step in
                                Text("→ \(step)").font(.caption2).foregroundStyle(.blue)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section(L10n.tr("diag.section.logs")) {
                    Picker(L10n.tr("diag.filter_level"), selection: $levelFilter) {
                        Text(L10n.tr("common.all")).tag(DiagnosticLogLevel?.none)
                        ForEach(DiagnosticLogLevel.allCases, id: \.self) { level in
                            Text(level.rawValue).tag(DiagnosticLogLevel?.some(level))
                        }
                    }
                    .pickerStyle(.segmented)

                    let visible = logger.entries.filter { levelFilter == nil || $0.level == levelFilter }.reversed()
                    ForEach(Array(visible)) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("[\(entry.level.rawValue)] \(entry.category)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(color(for: entry.level))
                                Spacer()
                                Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(entry.message)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle(L10n.tr("tab.diagnostics"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { _ = await coordinator.runActiveEngineSelfTest() }
                    } label: {
                        Image(systemName: "stethoscope")
                    }
                    .accessibilityLabel(L10n.tr("diag.run_selftest"))

                    Button {
                        exportURL = try? LogExporter.writeTemporaryExportFile(snapshot: snap, entries: logger.entries)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(L10n.tr("diag.export_logs"))

                    Button {
                        logger.clear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(L10n.tr("common.clear"))
                }
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let exportURL {
                    ShareFileSheet(items: [exportURL])
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing)
        }
    }

    private func color(for level: DiagnosticLogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
}
