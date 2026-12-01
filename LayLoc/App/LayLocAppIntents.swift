// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import AppIntents
import Foundation

@available(iOS 16.0, *)
public struct SetTargetCoordinateIntent: AppIntent {
    public static var title: LocalizedStringResource = "Set LayLoc Target Coordinate"
    public static var description = IntentDescription("Updates the target coordinate in LayLoc for authorized QA testing.")
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "Latitude")
    public var latitude: Double

    @Parameter(title: "Longitude")
    public var longitude: Double

    public init() {}

    public func perform() async throws -> some IntentResult {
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
    }
}
