// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum LogExporter {
    public static func buildRedactedReport(
        snapshot: DiagnosticSnapshot,
        entries: [DiagnosticLogEntry]
    ) -> String {
        let iso = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("=== LayLoc Diagnostic Report (Redacted) ===")
        lines.append("Generated: \(iso.string(from: Date()))")
        lines.append("App Version: \(snapshot.appVersion)")
        lines.append("iOS Version: \(snapshot.iosVersion)")
        lines.append("Device Model: \(snapshot.deviceModel)")
        lines.append("Permission: \(snapshot.permissionStatus) (\(snapshot.accuracyStatus))")
        lines.append("Engine: \(snapshot.engineDisplayName) | State: \(snapshot.engineState)")
        lines.append("Target: \(snapshot.simulatedCoordinateText)")
        lines.append("Measured: \(snapshot.measuredCoordinateText)")
        lines.append("System Source: \(snapshot.systemSourceLabel)")
        if let delta = snapshot.errorDeltaMeters {
            lines.append(String(format: "Error Delta: %.2f m", delta))
        }
        lines.append("Comms Status: \(snapshot.communicationStatus)")
        if let err = snapshot.latestError {
            lines.append("Latest Error [\(err.code)]: \(err.title) — \(err.detail)")
        }
        lines.append("")
        lines.append("=== Logs (\(entries.count) entries) ===")
        for entry in entries {
            lines.append("[\(iso.string(from: entry.timestamp))] [\(entry.level.rawValue)] [\(entry.category)] \(entry.message)")
        }
        return PrivacyGuard.redactSensitiveText(lines.joined(separator: "\n"))
    }

    public static func writeTemporaryExportFile(
        snapshot: DiagnosticSnapshot,
        entries: [DiagnosticLogEntry]
    ) throws -> URL {
        let text = buildRedactedReport(snapshot: snapshot, entries: entries)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LayLoc_Diagnostics_\(Int(Date().timeIntervalSince1970)).txt")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
