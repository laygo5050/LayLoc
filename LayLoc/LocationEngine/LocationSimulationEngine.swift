// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum EngineKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case localTunnelDVT
    case developerHostBridge
    case coreLocationGPX
    case mfiVirtualAccessory
    case externalMFiMonitor

    public var id: String { rawValue }
}

public struct EngineCapabilities: Equatable, Sendable {
    public let isSystemWide: Bool
    public let requiresCompanionHost: Bool
    public let requiresMFiCredentials: Bool
    public let requiresPhysicalAccessory: Bool
    public let reportedSourceLabel: String
    public let summaryKey: String
    public let limitationsKey: String

    public init(
        isSystemWide: Bool,
        requiresCompanionHost: Bool,
        requiresMFiCredentials: Bool,
        requiresPhysicalAccessory: Bool,
        reportedSourceLabel: String,
        summaryKey: String,
        limitationsKey: String
    ) {
        self.isSystemWide = isSystemWide
        self.requiresCompanionHost = requiresCompanionHost
        self.requiresMFiCredentials = requiresMFiCredentials
        self.requiresPhysicalAccessory = requiresPhysicalAccessory
        self.reportedSourceLabel = reportedSourceLabel
        self.summaryKey = summaryKey
        self.limitationsKey = limitationsKey
    }
}

public enum EngineRunState: Equatable, Sendable {
    case idle
    case starting
    case active
    case reconnecting(attempt: Int)
    case stopping
    case failed(StructuredSimulationError)

    public var displayLabel: String {
        switch self {
        case .idle: return "Idle"
        case .starting: return "Starting"
        case .active: return "Active"
        case .reconnecting(let attempt): return "Reconnecting (#\(attempt))"
        case .stopping: return "Stopping"
        case .failed(let err): return "Failed (\(err.code))"
        }
    }

    public var isRunning: Bool {
        switch self {
        case .starting, .active, .reconnecting: return true
        case .idle, .stopping, .failed: return false
        }
    }
}

public struct EngineSelfTestReport: Equatable, Sendable {
    public let engineKind: EngineKind
    public let passed: Bool
    public let summary: String
    public let checks: [String]

    public init(engineKind: EngineKind, passed: Bool, summary: String, checks: [String]) {
        self.engineKind = engineKind
        self.passed = passed
        self.summary = summary
        self.checks = checks
    }
}

public enum EngineFailure: LocalizedError {
    case structured(StructuredSimulationError)

    public var errorDescription: String? {
        if case .structured(let err) = self {
            return "[\(err.code)] \(err.title): \(err.detail)"
        }
        return nil
    }

    public var structuredError: StructuredSimulationError {
        if case .structured(let err) = self { return err }
        fatalError("Unreachable")
    }
}

@MainActor
public protocol LocationSimulationEngine: AnyObject {
    var kind: EngineKind { get }
    var displayName: String { get }
    var capabilities: EngineCapabilities { get }
    var state: EngineRunState { get }
    var communicationStatus: String { get }
    var onStateChange: ((EngineRunState) -> Void)? { get set }
    var onLog: ((DiagnosticLogLevel, String, String) -> Void)? { get set }

    func start(target: SimulatedTargetLocation) async throws
    func update(target: SimulatedTargetLocation) async throws
    func stopAndRestore(fallbackRealLocation: SimulatedTargetLocation?) async
    func runSelfTest() async -> EngineSelfTestReport
}
