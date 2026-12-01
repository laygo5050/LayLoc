// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Combine
import CoreLocation
import Foundation
import MapKit

public struct MapSearchSuggestion: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let title: String
    public let subtitle: String
    public let coordinate: CLLocationCoordinate2D?
    public let isoCountryCode: String?

    public static func == (lhs: MapSearchSuggestion, rhs: MapSearchSuggestion) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
public final class MapSearchService: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published public private(set) var suggestions: [MapSearchSuggestion] = []
    @Published public private(set) var isSearching = false
    @Published public private(set) var lastErrorMessage: String?

    private let completer = MKLocalSearchCompleter()
    private let geocoder = CLGeocoder()

    public override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    public func updateQuery(_ query: String, region: MKCoordinateRegion? = nil) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        lastErrorMessage = nil
        guard !trimmed.isEmpty else {
            suggestions = []
            completer.queryFragment = ""
            return
        }
        if let region {
            completer.region = region
        }
        completer.queryFragment = trimmed
    }

    public func search(query: String, region: MKCoordinateRegion? = nil) async -> [MapSearchSuggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        isSearching = true
        lastErrorMessage = nil
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        if let region {
            request.region = region
        }
        do {
            let response = try await MKLocalSearch(request: request).start()
            let mapped = response.mapItems.map { item in
                MapSearchSuggestion(
                    title: item.name ?? trimmed,
                    subtitle: item.placemark.title ?? "",
                    coordinate: item.placemark.coordinate,
                    isoCountryCode: item.placemark.isoCountryCode
                )
            }
            suggestions = mapped
            return mapped
        } catch {
            lastErrorMessage = error.localizedDescription
            return []
        }
    }

    public func reverseGeocode(coordinate: CLLocationCoordinate2D) async -> String? {
        let loc = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(loc)
            guard let p = placemarks.first else { return nil }
            let parts = [p.locality, p.subLocality, p.thoroughfare, p.name].compactMap { $0 }
            return parts.isEmpty ? p.country : parts.joined(separator: " ")
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    public nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results.prefix(8).map {
            MapSearchSuggestion(title: $0.title, subtitle: $0.subtitle, coordinate: nil, isoCountryCode: nil)
        }
        Task { @MainActor in
            self.suggestions = items
        }
    }

    public nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.lastErrorMessage = error.localizedDescription
        }
    }
}
