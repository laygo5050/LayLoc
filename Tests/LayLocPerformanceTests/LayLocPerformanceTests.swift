// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest
@testable import LayLoc

final class LayLocPerformanceTests: XCTestCase {
    func testNMEAGenerationAndGCJ02Throughput() throws {
        let loc = SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737, altitude: 20.0)
        measure {
            for i in 0..<500 {
                let shifted = CoordinateTransform.wgs84ToGCJ02(lat: loc.latitude + Double(i) * 1e-5, lon: loc.longitude)
                _ = CoordinateTransform.gcj02ToWGS84(lat: shifted.latitude, lon: shifted.longitude)
                _ = try? NMEA0183Generator.locationSentences(for: loc)
            }
        }
    }
}
