// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum GPXCodecError: LocalizedError {
    case invalidXML
    case emptyRoute

    public var errorDescription: String? {
        switch self {
        case .invalidXML: return "Unable to parse GPX XML document."
        case .emptyRoute: return "GPX file contains no valid waypoints, route points, or track points."
        }
    }
}

public enum GPXCodec {
    public static func parse(data: Data) throws -> SavedRoute {
        let delegate = GPXParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw GPXCodecError.invalidXML
        }
        let chosen = !delegate.trackPoints.isEmpty
            ? delegate.trackPoints
            : (!delegate.routePoints.isEmpty ? delegate.routePoints : delegate.waypoints)
        guard !chosen.isEmpty else {
            throw GPXCodecError.emptyRoute
        }
        return SavedRoute(
            name: delegate.parsedName ?? "Imported GPX Route",
            points: chosen
        )
    }

    public static func export(route: SavedRoute) throws -> Data {
        guard !route.points.isEmpty else {
            throw GPXCodecError.emptyRoute
        }
        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(#"<gpx version="1.1" creator="LayLoc" xmlns="http://www.topografix.com/GPX/1/1">"#)
        lines.append("  <trk>")
        lines.append("    <name>\(xmlEscaped(route.name))</name>")
        lines.append("    <trkseg>")
        for pt in route.points {
            lines.append(String(format: #"      <trkpt lat="%.7f" lon="%.7f">"#, pt.latitude, pt.longitude))
            lines.append(String(format: "        <ele>%.1f</ele>", pt.altitude))
            if let name = pt.name, !name.isEmpty {
                lines.append("        <name>\(xmlEscaped(name))</name>")
            }
            lines.append("      </trkpt>")
        }
        lines.append("    </trkseg>")
        lines.append("  </trk>")
        lines.append("</gpx>")
        return Data(lines.joined(separator: "\n").utf8)
    }

    private static func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private final class GPXParserDelegate: NSObject, XMLParserDelegate {
    var parsedName: String?
    var trackPoints: [RouteWaypoint] = []
    var routePoints: [RouteWaypoint] = []
    var waypoints: [RouteWaypoint] = []

    private var currentElement = ""
    private var currentLat: Double?
    private var currentLon: Double?
    private var currentEle: Double = 10.0
    private var currentPointName: String?
    private var activeContainer: String?
    private var textBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        textBuffer = ""
        if elementName == "trkpt" || elementName == "rtept" || elementName == "wpt" {
            activeContainer = elementName
            currentLat = attributeDict["lat"].flatMap(Double.init)
            currentLon = attributeDict["lon"].flatMap(Double.init)
            currentEle = 10.0
            currentPointName = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer.append(string)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "ele", let val = Double(trimmed) {
            currentEle = val
        } else if elementName == "name", !trimmed.isEmpty {
            if activeContainer != nil {
                currentPointName = trimmed
            } else if parsedName == nil {
                parsedName = trimmed
            }
        } else if elementName == activeContainer {
            if let lat = currentLat, let lon = currentLon,
               (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) {
                let wp = RouteWaypoint(latitude: lat, longitude: lon, altitude: currentEle, name: currentPointName)
                switch elementName {
                case "trkpt": trackPoints.append(wp)
                case "rtept": routePoints.append(wp)
                case "wpt": waypoints.append(wp)
                default: break
                }
            }
            activeContainer = nil
            currentLat = nil
            currentLon = nil
        }
        textBuffer = ""
    }
}
