// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import CoreLocation
import XCTest
@testable import LayLoc

final class CoordinateAndGeodesicTests: XCTestCase {
    func testMainlandChinaGCJ02RoundTripAndExclusions() {
        let bjLat = 39.9042
        let bjLon = 116.4074
        XCTAssertTrue(CoordinateTransform.isInMainlandChina(lat: bjLat, lon: bjLon))
        let gcj = CoordinateTransform.wgs84ToGCJ02(lat: bjLat, lon: bjLon)
        let restored = CoordinateTransform.gcj02ToWGS84(lat: gcj.latitude, lon: gcj.longitude)
        XCTAssertLessThan(abs(restored.latitude - bjLat), 1e-5)
        XCTAssertLessThan(abs(restored.longitude - bjLon), 1e-5)

        // HK, Macau, Taipei, Tokyo, SF must remain strictly untouched WGS-84
        for (lat, lon) in [(22.3193, 114.1694), (22.1987, 113.5439), (25.0330, 121.5654), (35.6762, 139.6503), (37.7749, -122.4194)] {
            XCTAssertFalse(CoordinateTransform.isInMainlandChina(lat: lat, lon: lon))
            let out = CoordinateTransform.wgs84ToGCJ02(lat: lat, lon: lon)
            XCTAssertEqual(out.latitude, lat, accuracy: 1e-12)
            XCTAssertEqual(out.longitude, lon, accuracy: 1e-12)
        }
    }

    func testGeodesicDistanceAndBearing() {
        let sh = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let bj = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)
        let dist = GeodesicMath.distanceMeters(from: sh, to: bj)
        XCTAssertGreaterThan(dist, 1_060_000)
        XCTAssertLessThan(dist, 1_080_000)

        let bearingEast = GeodesicMath.bearingDegrees(
            from: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            to: CLLocationCoordinate2D(latitude: 0, longitude: 1)
        )
        XCTAssertEqual(bearingEast, 90.0, accuracy: 0.1)
    }
}
