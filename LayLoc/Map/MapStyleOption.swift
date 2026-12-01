// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation
import MapKit

public enum MapStyleOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case satellite
    case hybrid
    case wgs84OSM

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .standard: return "map.style.standard"
        case .satellite: return "map.style.satellite"
        case .hybrid: return "map.style.hybrid"
        case .wgs84OSM: return "map.style.wgs84"
        }
    }

    public var attributionText: String {
        switch self {
        case .wgs84OSM: return "© OpenStreetMap contributors"
        case .standard, .satellite, .hybrid: return "Apple MapKit"
        }
    }

    public func makeOSMOverlay() -> MKTileOverlay {
        let overlay = MKTileOverlay(urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png")
        overlay.canReplaceMapContent = true
        overlay.maximumZ = 19
        return overlay
    }
}
