// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

@main
public struct LayLocApp: App {
    @StateObject private var container = AppContainer()
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            RootNavigationView(container: container)
                .preferredColorScheme(container.selectedAppearance.colorScheme)
                .onOpenURL { url in
                    container.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { newPhase in
                    container.coordinator.handleScenePhaseChanged(newPhase)
                }
        }
    }
}
