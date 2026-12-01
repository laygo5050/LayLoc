// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI

public enum RootTab: String, CaseIterable, Identifiable {
    case home
    case trajectory
    case favorites
    case diagnostics
    case settings

    public var id: String { rawValue }

    public var titleKey: String {
        switch self {
        case .home: return "tab.home"
        case .trajectory: return "tab.trajectory"
        case .favorites: return "tab.favorites"
        case .diagnostics: return "tab.diagnostics"
        case .settings: return "tab.settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .home: return "location.north.circle.fill"
        case .trajectory: return "point.topleft.down.curvedto.point.bottomright.up.fill"
        case .favorites: return "star.circle.fill"
        case .diagnostics: return "waveform.path.ecg.rectangle.fill"
        case .settings: return "gearshape.2.fill"
        }
    }
}

public struct RootNavigationView: View {
    @ObservedObject public var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedTab: RootTab? = .home

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    List(RootTab.allCases, selection: $selectedTab) { tab in
                        Label(L10n.tr(tab.titleKey), systemImage: tab.systemImage)
                            .tag(tab)
                            .accessibilityIdentifier("nav.tab.\(tab.rawValue)")
                    }
                    .navigationTitle("LayLoc")
                } detail: {
                    tabContent(selectedTab ?? .home)
                }
            } else {
                TabView(selection: Binding(
                    get: { selectedTab ?? .home },
                    set: { selectedTab = $0 }
                )) {
                    ForEach(RootTab.allCases) { tab in
                        tabContent(tab)
                            .tabItem {
                                Label(L10n.tr(tab.titleKey), systemImage: tab.systemImage)
                            }
                            .tag(tab)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: RootTab) -> some View {
        switch tab {
        case .home:
            LocationHomeView(container: container, coordinator: container.coordinator)
        case .trajectory:
            TrajectoryView(container: container, coordinator: container.coordinator)
        case .favorites:
            FavoritesView(
                container: container,
                favoritesRepo: container.favoritesRepository,
                historyRepo: container.historyRepository,
                onJumpToMap: { place in
                    container.coordinator.setTargetCoordinate(
                        latitude: place.latitude,
                        longitude: place.longitude,
                        altitude: place.altitude,
                        title: place.name
                    )
                    selectedTab = .home
                }
            )
        case .diagnostics:
            DiagnosticsView(coordinator: container.coordinator, logger: container.logger)
        case .settings:
            SettingsView(
                container: container,
                coordinator: container.coordinator,
                permissionManager: container.permissionManager
            )
        }
    }
}
