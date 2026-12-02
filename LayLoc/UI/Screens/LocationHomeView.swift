// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import MapKit
import SwiftUI

public struct LocationHomeView: View {
    @ObservedObject public var container: AppContainer
    @ObservedObject public var coordinator: LocationEngineCoordinator
    @ObservedObject private var searchService: MapSearchService

    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
        span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
    )
    @State private var mapStyle: MapStyleOption = .standard
    @State private var searchQuery = ""
    @State private var showSearchResults = false
    @State private var showCoordinateSheet = false
    @State private var showJoystick = false
    @State private var showFavoritesQuickSheet = false
    @State private var showPairingSheet = false

    public init(container: AppContainer, coordinator: LocationEngineCoordinator) {
        self.container = container
        self.coordinator = coordinator
        self.searchService = container.searchService
    }

    private var needsPairing: Bool {
        switch coordinator.selectedEngineKind {
        case .localTunnelDVT:
            return !container.hasLocalPairingFile
        case .developerHostBridge:
            return !container.isPaired
        case .coreLocationGPX, .mfiVirtualAccessory, .externalMFiMonitor:
            return false
        }
    }

    private var displayedTargetCoordinate: CLLocationCoordinate2D {
        if coordinator.useGCJ02DisplayConversion && mapStyle != .wgs84OSM {
            return CoordinateTransform.wgs84ToGCJ02(
                lat: coordinator.targetLocation.latitude,
                lon: coordinator.targetLocation.longitude
            )
        }
        return coordinator.targetLocation.coordinate
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                InteractiveMapView(
                    region: $region,
                    mapStyle: mapStyle,
                    targetCoordinate: displayedTargetCoordinate,
                    targetHeadingDegrees: coordinator.joystickController.isActive ? coordinator.joystickController.headingDegrees : nil,
                    realCoordinate: coordinator.realBaselineLocation?.coordinate,
                    onSelectCoordinate: { coord in
                        let isGCJ = coordinator.useGCJ02DisplayConversion && mapStyle != .wgs84OSM
                        coordinator.setTargetCoordinate(
                            latitude: coord.latitude,
                            longitude: coord.longitude,
                            inputIsGCJ02FromMap: isGCJ
                        )
                        Task {
                            if let name = await searchService.reverseGeocode(coordinate: coord) {
                                coordinator.targetTitle = name
                            }
                        }
                    }
                )
                .ignoresSafeArea(edges: .top)

                VStack(spacing: 10) {
                    searchAndStatusHeader
                    if showSearchResults && !searchService.suggestions.isEmpty {
                        searchSuggestionsCard
                    }
                    Spacer()
                    if showJoystick {
                        JoystickPadView(
                            controller: coordinator.joystickController,
                            onActivateMotion: { coordinator.startJoystickTickingIfNeeded() },
                            onClose: { showJoystick = false }
                        )
                    }
                    bottomControlDeck
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showPairingSheet) {
                PairingSheet(container: container)
            }
            .sheet(isPresented: $showCoordinateSheet) {
                CoordinateInputSheet(initial: coordinator.targetLocation) { lat, lon, alt, isGCJ02 in
                    coordinator.setTargetCoordinate(
                        latitude: lat,
                        longitude: lon,
                        altitude: alt,
                        inputIsGCJ02FromMap: isGCJ02
                    )
                    region.center = displayedTargetCoordinate
                }
            }
            .sheet(isPresented: $showFavoritesQuickSheet) {
                NavigationStack {
                    FavoritesView(
                        container: container,
                        favoritesRepo: container.favoritesRepository,
                        historyRepo: container.historyRepository,
                        onJumpToMap: { place in
                            coordinator.setTargetCoordinate(
                                latitude: place.latitude,
                                longitude: place.longitude,
                                altitude: place.altitude,
                                title: place.name
                            )
                            region.center = displayedTargetCoordinate
                            showFavoritesQuickSheet = false
                        }
                    )
                }
            }
        }
    }

    private var searchAndStatusHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("home.search_placeholder"), text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onChange(of: searchQuery) { newValue in
                        showSearchResults = !newValue.isEmpty
                        searchService.updateQuery(newValue, region: region)
                    }
                    .onSubmit {
                        Task {
                            _ = await searchService.search(query: searchQuery, region: region)
                            showSearchResults = true
                        }
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        showSearchResults = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack {
                Button {
                    showPairingSheet = true
                } label: {
                    if needsPairing {
                        StatusPill(
                            title: L10n.tr("home.pill.pair_now"),
                            systemImage: "link.badge.plus",
                            color: .orange
                        )
                    } else if coordinator.engineState.isRunning {
                        StatusPill(
                            title: L10n.tr("home.status.simulating"),
                            systemImage: "dot.radiowaves.left.and.right",
                            color: .green
                        )
                    } else {
                        StatusPill(
                            title: L10n.tr(
                                coordinator.selectedEngineKind == .localTunnelDVT
                                    ? "home.pill.local_ready"
                                    : "home.pill.paired_ready"
                            ),
                            systemImage: "checkmark.circle.fill",
                            color: .green
                        )
                    }
                }
                .accessibilityIdentifier("home.pair_button")
                Spacer()
            }
        }
    }

    private var searchSuggestionsCard: some View {
        GlassCard {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(searchService.suggestions) { item in
                        Button {
                            showSearchResults = false
                            Task {
                                if let coord = item.coordinate {
                                    applySearchItem(title: item.title, coord: coord, iso: item.isoCountryCode)
                                } else {
                                    let resolved = await searchService.search(query: "\(item.title) \(item.subtitle)", region: region)
                                    if let first = resolved.first, let coord = first.coordinate {
                                        applySearchItem(title: first.title, coord: coord, iso: first.isoCountryCode)
                                    }
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline.weight(.medium))
                                if !item.subtitle.isEmpty {
                                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 180)
        }
    }

    private var bottomControlDeck: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.targetTitle)
                            .font(.headline)
                            .lineLimit(1)
                        Text(String(format: "%.5f, %.5f", coordinator.targetLocation.latitude, coordinator.targetLocation.longitude))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button { showCoordinateSheet = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(L10n.tr("coord.title"))

                    Button { showFavoritesQuickSheet = true } label: {
                        Image(systemName: "star")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(L10n.tr("favorites.segment.places"))

                    Button {
                        withAnimation { showJoystick.toggle() }
                    } label: {
                        Image(systemName: "gamecontroller")
                    }
                    .buttonStyle(.bordered)
                    .tint(showJoystick ? .accentColor : .secondary)
                    .accessibilityLabel(L10n.tr("joystick.title"))

                    Menu {
                        ForEach(MapStyleOption.allCases) { style in
                            Button {
                                mapStyle = style
                            } label: {
                                Label(L10n.tr(style.localizationKey), systemImage: mapStyle == style ? "checkmark" : "map")
                            }
                        }
                    } label: {
                        Image(systemName: "map")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(L10n.tr("home.map_style_button"))
                }

                if case .failed(let err) = coordinator.engineState {
                    Text("[\(err.code)] \(err.title)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    if needsPairing {
                        Button {
                            showPairingSheet = true
                        } label: {
                            Label(L10n.tr("home.action.pair_and_start"), systemImage: "link.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .accessibilityIdentifier("home.start_button")
                    } else if coordinator.engineState.isRunning {
                        Button {
                            Task { await coordinator.stopAndRestoreRealLocation() }
                        } label: {
                            Label(L10n.tr("home.action.stop_restore"), systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .accessibilityIdentifier("home.stop_button")

                        Button {
                            Task { await coordinator.startFixedSimulation() }
                        } label: {
                            Label(L10n.tr("home.action.update"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("home.start_button")
                    } else {
                        Button {
                            Task { await coordinator.startFixedSimulation() }
                        } label: {
                            Label(L10n.tr("home.action.start"), systemImage: "location.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("home.start_button")
                    }
                }
            }
        }
    }

    private func applySearchItem(title: String, coord: CLLocationCoordinate2D, iso: String?) {
        let shouldConvert = coordinator.useGCJ02DisplayConversion &&
            CoordinateTransform.shouldApplyGCJ02(lat: coord.latitude, lon: coord.longitude, isoCountryCode: iso)
        coordinator.setTargetCoordinate(
            latitude: coord.latitude,
            longitude: coord.longitude,
            title: title,
            inputIsGCJ02FromMap: shouldConvert
        )
        region.center = displayedTargetCoordinate
    }
}
