// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import Foundation

public enum GeodesicMath {
    public static let earthRadiusMeters = 6_371_000.0

    public static func distanceMeters(
        from a: CLLocationCoordinate2D,
        to b: CLLocationCoordinate2D
    ) -> Double {
        let phi1 = a.latitude * .pi / 180.0
        let phi2 = b.latitude * .pi / 180.0
        let dPhi = (b.latitude - a.latitude) * .pi / 180.0
        let dLam = (b.longitude - a.longitude) * .pi / 180.0
        let h = sin(dPhi / 2.0) * sin(dPhi / 2.0)
            + cos(phi1) * cos(phi2) * sin(dLam / 2.0) * sin(dLam / 2.0)
        return 2.0 * earthRadiusMeters * atan2(sqrt(h), sqrt(max(0.0, 1.0 - h)))
    }

    public static func bearingDegrees(
        from a: CLLocationCoordinate2D,
        to b: CLLocationCoordinate2D
    ) -> Double {
        let phi1 = a.latitude * .pi / 180.0
        let phi2 = b.latitude * .pi / 180.0
        let dLam = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLam) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLam)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    public static func destinationPoint(
        from origin: CLLocationCoordinate2D,
        distanceMeters: Double,
        bearingDegrees: Double
    ) -> CLLocationCoordinate2D {
        let angDist = distanceMeters / earthRadiusMeters
        let brg = bearingDegrees * .pi / 180.0
        let phi1 = origin.latitude * .pi / 180.0
        let lam1 = origin.longitude * .pi / 180.0
        let phi2 = asin(sin(phi1) * cos(angDist) + cos(phi1) * sin(angDist) * cos(brg))
        let lam2 = lam1 + atan2(
            sin(brg) * sin(angDist) * cos(phi1),
            cos(angDist) - sin(phi1) * sin(phi2)
        )
        let lat = phi2 * 180.0 / .pi
        let lon = ((lam2 * 180.0 / .pi + 540.0).truncatingRemainder(dividingBy: 360.0)) - 180.0
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    public static func polylineDistanceMeters(_ points: [CLLocationCoordinate2D]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(points.count - 1) {
            total += distanceMeters(from: points[i], to: points[i + 1])
        }
        return total
    }

    public static func formatDistance(_ meters: Double) -> String {
        guard meters.isFinite, meters >= 0 else { return "—" }
        if meters < 1000.0 {
            return String(format: "%.0f m", meters)
        }
        return String(format: "%.2f km", meters / 1000.0)
    }
}
