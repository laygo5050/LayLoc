// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import MapKit
import SwiftUI
import UniformTypeIdentifiers

public struct TrajectoryView: View {
    @ObservedObject public var container: AppContainer
    @ObservedObject public var coordinator: LocationEngineCoordinator

    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
        span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
    )
    @State private var routeName: String = "QA Test Route"
    @State private var waypoints: [RouteWaypoint] = []
    @State private var plannedPoints: [RouteWaypoint] = []
    @State private var playbackMode: RoutePlaybackMode = .once
    @State private var speedPreset: MovementSpeedPreset = .running
    @State private var customSpeedMps: Double = 3.0
    @State private var startProgressFraction: Double = 0.0
    @State private var isFreehandMode = false
    @State private var showGPXImporter = false
    @State private var shareURL: URL?
    @State private var statusBanner: String?

    public init(container: AppContainer, coordinator: LocationEngineCoordinator) {
        self.container = container
        self.coordinator = coordinator
    }

    private var activeRoutePoints: [RouteWaypoint] {
        plannedPoints.isEmpty ? waypoints : plannedPoints
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    InteractiveMapView(
                        region: $region,
                        mapStyle: .standard,
                        targetCoordinate: coordinator.trajectoryProgress?.currentLocation.coordinate,
                        waypoints: waypoints.map(\.coordinate),
                        routePolyline: activeRoutePoints.map(\.coordinate),
                        onSelectCoordinate: { coord in
                            guard !isFreehandMode else { return }
                            waypoints.append(RouteWaypoint(latitude: coord.latitude, longitude: coord.longitude, altitude: coordinator.targetLocation.altitude))
                            plannedPoints = waypoints
                        }
                    )
                    if isFreehandMode {
                        FreehandDrawingOverlay(
                            mapRegion: region,
                            onCommitStroke: { coords in
                                let raw = coords.map { RouteWaypoint(latitude: $0.latitude, longitude: $0.longitude) }
                                let smoothed = RoutePlannerService.smoothFreehandPoints(raw)
                                waypoints.append(contentsOf: smoothed)
                                plannedPoints = waypoints
                            },
                            onCancel: { isFreehandMode = false }
                        )
                    }
                }
                .frame(minHeight: 260, maxHeight: 360)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let statusBanner {
                            Text(statusBanner).font(.caption).foregroundStyle(.blue)
                        }

                        if let prog = coordinator.trajectoryProgress {
                            playbackStatusCard(prog)
                        }

                        routeBuilderCard
                        playbackOptionsCard
                        savedRoutesCard
                    }
                    .padding()
                }
            }
            .navigationTitle(L10n.tr("tab.trajectory"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showGPXImporter = true } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel(L10n.tr("trajectory.import_gpx"))

                    Button { exportCurrentGPX() } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(activeRoutePoints.isEmpty)
                    .accessibilityLabel(L10n.tr("trajectory.export_gpx"))
                }
            }
            .sheet(isPresented: $showGPXImporter) {
                DocumentImportSheet(contentTypes: [.xml, .data]) { url in
                    importGPX(from: url)
                }
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    ShareFileSheet(items: [shareURL])
                }
            }
        }
    }

    private func playbackStatusCard(_ prog: TrajectoryProgress) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(L10n.tr("trajectory.progress")): \(Int(prog.progressFraction * 100))%")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let eta = prog.etaSeconds {
                        Text(String(format: "ETA %.0fs", eta))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: prog.progressFraction)
                HStack {
                    Text("\(L10n.tr("trajectory.covered")): \(GeodesicMath.formatDistance(prog.distanceCoveredMeters))")
                    Spacer()
                    Text("\(L10n.tr("trajectory.laps")): \(prog.lapCount)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button(prog.state == .paused ? L10n.tr("common.resume") : L10n.tr("common.pause")) {
                        coordinator.setTrajectoryPaused(prog.state != .paused)
                    }
                    .buttonStyle(.bordered)
                    Button(L10n.tr("common.cancel")) {
                        coordinator.cancelTrajectory()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }
        }
    }

    private var routeBuilderCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField(L10n.tr("trajectory.route_name"), text: $routeName)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Text("\(L10n.tr("trajectory.points_count")): \(activeRoutePoints.count)")
                    Spacer()
                    Text(GeodesicMath.formatDistance(GeodesicMath.polylineDistanceMeters(activeRoutePoints.map(\.coordinate))))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button(L10n.tr("trajectory.snap_roads")) {
                        Task {
                            let snapped = try? await RoutePlannerService.planRoadSnappedRoute(waypoints: waypoints)
                            if let snapped, !snapped.isEmpty {
                                plannedPoints = snapped
                                statusBanner = L10n.tr("trajectory.roads_snapped")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(waypoints.count < 2)

                    Button(L10n.tr("trajectory.freehand")) {
                        isFreehandMode.toggle()
                    }
                    .buttonStyle(.bordered)

                    Button(L10n.tr("common.save")) {
                        let r = SavedRoute(name: routeName, points: activeRoutePoints, playbackMode: playbackMode, speedMps: customSpeedMps)
                        container.saveRoute(r)
                        statusBanner = L10n.tr("trajectory.saved")
                    }
                    .buttonStyle(.bordered)
                    .disabled(activeRoutePoints.count < 2)

                    Button(L10n.tr("common.clear")) {
                        waypoints.removeAll()
                        plannedPoints.removeAll()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
                .font(.caption)
            }
        }
    }

    private var playbackOptionsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Picker(L10n.tr("trajectory.loop_mode"), selection: $playbackMode) {
                    ForEach(RoutePlaybackMode.allCases) { mode in
                        Text(L10n.tr(mode.localizationKey)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    ForEach(MovementSpeedPreset.allCases) { preset in
                        Button(L10n.tr(preset.localizationKey)) {
                            speedPreset = preset
                            customSpeedMps = preset.defaultSpeedMps
                            coordinator.setTrajectorySpeed(customSpeedMps)
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .tint(speedPreset == preset ? .accentColor : .secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "%@: %.1f m/s (%.1f km/h)", L10n.tr("trajectory.speed"), customSpeedMps, customSpeedMps * 3.6))
                        .font(.caption.monospacedDigit())
                    Slider(value: $customSpeedMps, in: 0.5...40.0, step: 0.5)
                        .onChange(of: customSpeedMps) { newSpeed in
                            coordinator.setTrajectorySpeed(newSpeed)
                        }
                }

                Toggle(L10n.tr("trajectory.deterministic"), isOn: $coordinator.deterministicReplayEnabled)
                    .font(.caption)

                Button {
                    let route = SavedRoute(name: routeName, points: activeRoutePoints, playbackMode: playbackMode, speedMps: customSpeedMps)
                    Task {
                        await coordinator.startTrajectory(
                            route: route,
                            mode: playbackMode,
                            speedMps: customSpeedMps,
                            startFraction: startProgressFraction
                        )
                    }
                } label: {
                    Label(L10n.tr("trajectory.start_playback"), systemImage: "play.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(activeRoutePoints.count < 2)
            }
        }
    }

    private var savedRoutesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("trajectory.saved_routes"))
                    .font(.subheadline.weight(.semibold))
                if container.savedRoutes.isEmpty {
                    Text(L10n.tr("trajectory.no_saved_routes"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(container.savedRoutes) { route in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(route.name).font(.subheadline)
                                Text("\(route.points.count) pts · \(GeodesicMath.formatDistance(route.totalDistanceMeters))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L10n.tr("common.load")) {
                                routeName = route.name
                                waypoints = route.points
                                plannedPoints = route.points
                                playbackMode = route.playbackMode
                                customSpeedMps = route.speedMps
                                if let first = route.points.first {
                                    region.center = first.coordinate
                                }
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        Divider()
                    }
                }
            }
        }
    }

    private func importGPX(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let parsed = try? GPXCodec.parse(data: data) else {
            statusBanner = L10n.tr("trajectory.gpx_import_failed")
            return
        }
        routeName = parsed.name
        waypoints = parsed.points
        plannedPoints = parsed.points
        if let first = parsed.points.first {
            region.center = first.coordinate
        }
        container.saveRoute(parsed)
        statusBanner = L10n.tr("trajectory.gpx_imported")
    }

    private func exportCurrentGPX() {
        let route = SavedRoute(name: routeName, points: activeRoutePoints, playbackMode: playbackMode, speedMps: customSpeedMps)
        guard let data = try? GPXCodec.export(route: route) else { return }
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(routeName.replacingOccurrences(of: " ", with: "_")).gpx")
        try? data.write(to: outURL, options: .atomic)
        shareURL = outURL
    }
}
