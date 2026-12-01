// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import Foundation
import OSLog

@MainActor
public final class StructuredLogger: ObservableObject {
    @Published public private(set) var entries: [DiagnosticLogEntry] = []

    private let maxEntries: Int
    private let osLogger = Logger(subsystem: "dev.layloc.ios", category: "diagnostics")
    private let logFileURL: URL?

    public init(maxEntries: Int = 600, persistToDisk: Bool = true) {
        self.maxEntries = maxEntries
        if persistToDisk,
           let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = base.appendingPathComponent("LayLoc/Logs", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.logFileURL = dir.appendingPathComponent("layloc-diagnostics.jsonl")
        } else {
            self.logFileURL = nil
        }
    }

    public func log(
        _ level: DiagnosticLogLevel,
        category: String,
        _ message: String
    ) {
        let safeMessage = PrivacyGuard.redactSensitiveText(message)
        let entry = DiagnosticLogEntry(level: level, category: category, message: safeMessage)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }

        switch level {
        case .debug: osLogger.debug("[\(category, privacy: .public)] \(safeMessage, privacy: .public)")
        case .info: osLogger.info("[\(category, privacy: .public)] \(safeMessage, privacy: .public)")
        case .warning: osLogger.warning("[\(category, privacy: .public)] \(safeMessage, privacy: .public)")
        case .error: osLogger.error("[\(category, privacy: .public)] \(safeMessage, privacy: .public)")
        }

        appendToDisk(entry)
    }

    public func clear() {
        entries.removeAll()
        if let logFileURL {
            try? Data().write(to: logFileURL, options: .atomic)
        }
    }

    private func appendToDisk(_ entry: DiagnosticLogEntry) {
        guard let logFileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A)
        if FileManager.default.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: logFileURL, options: .atomic)
        }
    }
}
