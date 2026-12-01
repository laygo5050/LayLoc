// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import MapKit
import SwiftUI
import UIKit

public final class LayLocPinAnnotation: NSObject, MKAnnotation {
    public enum Kind {
        case target
        case realDevice
        case waypoint(Int)
    }

    public dynamic var coordinate: CLLocationCoordinate2D
    public var title: String?
    public var subtitle: String?
    public let kind: Kind
    public let headingDegrees: Double?

    public init(
        coordinate: CLLocationCoordinate2D,
        title: String? = nil,
        subtitle: String? = nil,
        kind: Kind,
        headingDegrees: Double? = nil
    ) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.headingDegrees = headingDegrees
    }
}

public struct InteractiveMapView: UIViewRepresentable {
    @Binding public var region: MKCoordinateRegion
    public var mapStyle: MapStyleOption
    public var targetCoordinate: CLLocationCoordinate2D?
    public var targetHeadingDegrees: Double?
    public var realCoordinate: CLLocationCoordinate2D?
    public var waypoints: [CLLocationCoordinate2D]
    public var routePolyline: [CLLocationCoordinate2D]
    public var onSelectCoordinate: (CLLocationCoordinate2D) -> Void

    public init(
        region: Binding<MKCoordinateRegion>,
        mapStyle: MapStyleOption,
        targetCoordinate: CLLocationCoordinate2D?,
        targetHeadingDegrees: Double? = nil,
        realCoordinate: CLLocationCoordinate2D? = nil,
        waypoints: [CLLocationCoordinate2D] = [],
        routePolyline: [CLLocationCoordinate2D] = [],
        onSelectCoordinate: @escaping (CLLocationCoordinate2D) -> Void
    ) {
        self._region = region
        self.mapStyle = mapStyle
        self.targetCoordinate = targetCoordinate
        self.targetHeadingDegrees = targetHeadingDegrees
        self.realCoordinate = realCoordinate
        self.waypoints = waypoints
        self.routePolyline = routePolyline
        self.onSelectCoordinate = onSelectCoordinate
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsCompass = true
        map.showsScale = true
        map.isRotateEnabled = true
        map.isPitchEnabled = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        map.setRegion(region, animated: false)
        return map
    }

    public func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        applyStyle(to: map, coordinator: context.coordinator)

        if abs(map.region.center.latitude - region.center.latitude) > 0.0005 ||
            abs(map.region.center.longitude - region.center.longitude) > 0.0005 ||
            abs(map.region.span.latitudeDelta - region.span.latitudeDelta) > 0.001 {
            if !context.coordinator.isUserPanning {
                map.setRegion(region, animated: true)
            }
        }

        // Refresh annotations cleanly
        map.removeAnnotations(map.annotations)
        if let realCoordinate {
            map.addAnnotation(
                LayLocPinAnnotation(
                    coordinate: realCoordinate,
                    title: "Real GPS",
                    kind: .realDevice
                )
            )
        }
        for (idx, wp) in waypoints.enumerated() {
            map.addAnnotation(
                LayLocPinAnnotation(
                    coordinate: wp,
                    title: "#\(idx + 1)",
                    kind: .waypoint(idx + 1)
                )
            )
        }
        if let targetCoordinate {
            map.addAnnotation(
                LayLocPinAnnotation(
                    coordinate: targetCoordinate,
                    title: "Target",
                    kind: .target,
                    headingDegrees: targetHeadingDegrees
                )
            )
        }

        // Refresh route polyline
        let existingPolylines = map.overlays.compactMap { $0 as? MKPolyline }
        map.removeOverlays(existingPolylines)
        if routePolyline.count >= 2 {
            let line = MKPolyline(coordinates: routePolyline, count: routePolyline.count)
            map.addOverlay(line, level: .aboveLabels)
        }
    }

    private func applyStyle(to map: MKMapView, coordinator: Coordinator) {
        guard coordinator.currentStyle != mapStyle else { return }
        coordinator.currentStyle = mapStyle
        let tileOverlays = map.overlays.compactMap { $0 as? MKTileOverlay }
        map.removeOverlays(tileOverlays)
        switch mapStyle {
        case .standard:
            map.mapType = .standard
        case .satellite:
            map.mapType = .satellite
        case .hybrid:
            map.mapType = .hybrid
        case .wgs84OSM:
            map.mapType = .standard
            map.addOverlay(mapStyle.makeOSMOverlay(), level: .aboveLabels)
        }
    }

    public final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: InteractiveMapView
        var currentStyle: MapStyleOption?
        var isUserPanning = false

        init(_ parent: InteractiveMapView) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let map = recognizer.view as? MKMapView else { return }
            let pt = recognizer.location(in: map)
            let coord = map.convert(pt, toCoordinateFrom: map)
            parent.onSelectCoordinate(coord)
        }

        public func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            isUserPanning = true
        }

        public func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            isUserPanning = false
            DispatchQueue.main.async {
                self.parent.region = mapView.region
            }
        }

        public func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let polyline = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: polyline)
                r.strokeColor = UIColor.systemBlue
                r.lineWidth = 4.5
                r.lineCap = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        public func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? LayLocPinAnnotation else { return nil }
            let id = "layloc.pin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: id)
            view.annotation = pin
            view.canShowCallout = true
            switch pin.kind {
            case .target:
                view.markerTintColor = .systemBlue
                view.glyphImage = UIImage(systemName: pin.headingDegrees != nil ? "location.north.fill" : "mappin.and.ellipse")
            case .realDevice:
                view.markerTintColor = .systemTeal
                view.glyphImage = UIImage(systemName: "dot.radiowaves.left.and.right")
            case .waypoint(let idx):
                view.markerTintColor = .systemOrange
                view.glyphText = "\(idx)"
            }
            return view
        }
    }
}
