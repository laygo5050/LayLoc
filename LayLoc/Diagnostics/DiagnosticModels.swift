// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum DiagnosticErrorCategory: String, Codable, Sendable {
    case permission
    case credential
    case transport
    case bridge
    case systemPolicy
    case configuration
    case internalError
}

public struct StructuredSimulationError: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let code: String
    public let category: DiagnosticErrorCategory
    public let title: String
    public let detail: String
    public let probableCauses: [String]
    public let remediationSteps: [String]
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        code: String,
        category: DiagnosticErrorCategory,
        title: String,
        detail: String,
        probableCauses: [String],
        remediationSteps: [String],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.code = code
        self.category = category
        self.title = title
        self.detail = detail
        self.probableCauses = probableCauses
        self.remediationSteps = remediationSteps
        self.timestamp = timestamp
    }
}

public struct DiagnosticSnapshot: Equatable, Sendable {
    public var appVersion: String
    public var iosVersion: String
    public var deviceModel: String
    public var permissionStatus: String
    public var accuracyStatus: String
    public var engineDisplayName: String
    public var engineState: String
    public var simulatedCoordinateText: String
    public var measuredCoordinateText: String
    public var systemSourceLabel: String
    public var errorDeltaMeters: Double?
    public var lastLocationUpdateAt: Date?
    public var sessionUptimeSeconds: TimeInterval
    public var communicationStatus: String
    public var latestError: StructuredSimulationError?

    public init(
        appVersion: String = "1.0.0 (1)",
        iosVersion: String = "",
        deviceModel: String = "",
        permissionStatus: String = "Not Determined",
        accuracyStatus: String = "Full",
        engineDisplayName: String = "",
        engineState: String = "Idle",
        simulatedCoordinateText: String = "—",
        measuredCoordinateText: String = "—",
        systemSourceLabel: String = "Unknown",
        errorDeltaMeters: Double? = nil,
        lastLocationUpdateAt: Date? = nil,
        sessionUptimeSeconds: TimeInterval = 0,
        communicationStatus: String = "Disconnected",
        latestError: StructuredSimulationError? = nil
    ) {
        self.appVersion = appVersion
        self.iosVersion = iosVersion
        self.deviceModel = deviceModel
        self.permissionStatus = permissionStatus
        self.accuracyStatus = accuracyStatus
        self.engineDisplayName = engineDisplayName
        self.engineState = engineState
        self.simulatedCoordinateText = simulatedCoordinateText
        self.measuredCoordinateText = measuredCoordinateText
        self.systemSourceLabel = systemSourceLabel
        self.errorDeltaMeters = errorDeltaMeters
        self.lastLocationUpdateAt = lastLocationUpdateAt
        self.sessionUptimeSeconds = sessionUptimeSeconds
        self.communicationStatus = communicationStatus
        self.latestError = latestError
    }
}

public enum DiagnosticLogLevel: String, CaseIterable, Codable, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

public struct DiagnosticLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: DiagnosticLogLevel
    public let category: String
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: DiagnosticLogLevel,
        category: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }
}
