// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import AppIntents
import Foundation

@available(iOS 16.0, *)
public struct SetTargetCoordinateIntent: AppIntent {
    public static var title: LocalizedStringResource = "Set LayLoc Target Coordinate"
    public static var description = IntentDescription("Updates the target coordinate in LayLoc and starts simulation for authorized QA testing.")
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "Latitude")
    public var latitude: Double

    @Parameter(title: "Longitude")
    public var longitude: Double

    @Parameter(title: "Label")
    public var label: String?

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        if let container = AppContainer.shared {
            container.coordinator.setTargetCoordinate(
                latitude: latitude,
                longitude: longitude,
                title: label
            )
            await container.coordinator.startFixedSimulation()
        }
        return .result()
    }
}

@available(iOS 16.0, *)
public struct StartLayLocSimulationIntent: AppIntent {
    public static var title: LocalizedStringResource = "Start LayLoc Simulation"
    public static var description = IntentDescription("Starts location simulation on the active LayLoc target.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        if let container = AppContainer.shared {
            await container.coordinator.startFixedSimulation()
        }
        return .result()
    }
}

@available(iOS 16.0, *)
public struct StopLayLocSimulationIntent: AppIntent {
    public static var title: LocalizedStringResource = "Stop LayLoc Simulation"
    public static var description = IntentDescription("Stops location simulation and restores real GPS in LayLoc.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        if let container = AppContainer.shared {
            await container.coordinator.stopAndRestoreRealLocation()
        }
        return .result()
    }
}

@available(iOS 16.0, *)
public struct LayLocShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetTargetCoordinateIntent(),
            phrases: ["Set location in \(.applicationName)"],
            shortTitle: "Set Location",
            systemImageName: "location.fill"
        )
        AppShortcut(
            intent: StartLayLocSimulationIntent(),
            phrases: ["Start simulation in \(.applicationName)"],
            shortTitle: "Start Simulation",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: StopLayLocSimulationIntent(),
            phrases: ["Stop simulation in \(.applicationName)"],
            shortTitle: "Stop Simulation",
            systemImageName: "stop.fill"
        )
    }
}
