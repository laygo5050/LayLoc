// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import Foundation
import MapKit

public enum RoutePlannerService {
    public static func planRoadSnappedRoute(
        waypoints: [RouteWaypoint],
        transportType: MKDirectionsTransportType = .walking
    ) async throws -> [RouteWaypoint] {
        guard waypoints.count >= 2 else { return waypoints }
        var stitched: [RouteWaypoint] = []
        for idx in 0..<(waypoints.count - 1) {
            let start = waypoints[idx]
            let end = waypoints[idx + 1]
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: start.coordinate))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: end.coordinate))
            req.transportType = transportType

            do {
                let response = try await MKDirections(request: req).calculate()
                if let route = response.routes.first {
                    let count = route.polyline.pointCount
                    var coords = Array(repeating: CLLocationCoordinate2D(), count: count)
                    route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
                    for (cIdx, c) in coords.enumerated() {
                        if idx > 0 && cIdx == 0 { continue }
                        stitched.append(RouteWaypoint(latitude: c.latitude, longitude: c.longitude, altitude: start.altitude))
                    }
                    continue
                }
            } catch {
                // Fallback to direct geodesic segment if Apple Directions is unavailable offline.
            }
            if idx == 0 { stitched.append(start) }
            stitched.append(end)
        }
        return stitched
    }

    public static func smoothFreehandPoints(_ points: [RouteWaypoint], minSpacingMeters: Double = 4.0) -> [RouteWaypoint] {
        guard points.count > 2 else { return points }
        var filtered: [RouteWaypoint] = [points[0]]
        for pt in points.dropFirst() {
            if let last = filtered.last,
               GeodesicMath.distanceMeters(from: last.coordinate, to: pt.coordinate) >= minSpacingMeters {
                filtered.append(pt)
            }
        }
        if let lastOrig = points.last, let lastKept = filtered.last, lastOrig.id != lastKept.id {
            filtered.append(lastOrig)
        }
        return filtered
    }
}
