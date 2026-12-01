// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

import CoreLocation
import Foundation

public struct SimulatedTargetLocation: Equatable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var speedKnots: Double
    public var courseDegrees: Double

    public init(
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0,
        speedKnots: Double = 0.0,
        courseDegrees: Double = 0.0
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.speedKnots = speedKnots
        self.courseDegrees = courseDegrees
    }

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

public enum NMEA0183Error: LocalizedError {
    case coordinateOutOfRange

    public var errorDescription: String? {
        "Coordinate is out of valid WGS-84 range (-90..90 lat, -180..180 lon)."
    }
}

public enum NMEA0183Generator {
    private static let egm96CoarseGrid: [[Double]] = [
        [ 13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6,  13.6],
        [  6.0,  15.0, -27.0, -46.0, -10.0,  61.0,  48.0,  17.0, -13.0, -35.0, -26.0,  15.0,   6.0],
        [-10.0, -22.0, -36.0, -26.0, -44.0,  33.0,  36.0,  15.0, -21.0, -37.0,  10.0,  32.0, -10.0],
        [ 22.0,  -6.0, -12.0,  12.0,  -8.0,  10.0,  17.0, -13.0, -45.0, -76.0,  55.0,  75.0,  22.0],
        [ 34.0, -12.0, -10.0,   2.0,  18.0,  -4.0,  22.0,  30.0,  23.0, -28.0, -29.0,  27.0,  34.0],
        [-51.0, -56.0, -37.0, -10.0,  19.0,  17.0,  21.0,  26.0,  36.0,   4.0, -23.0, -33.0, -51.0],
        [-29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5],
    ]

    public static func checksum(for body: String) -> UInt8 {
        body.utf8.reduce(0) { $0 ^ $1 }
    }

    public static func sentence(body: String) -> String {
        String(format: "$%@*%02X\r\n", body, checksum(for: body))
    }

    public static func verifyChecksum(_ fullSentence: String) -> Bool {
        let trimmed = fullSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("$"), let starIdx = trimmed.lastIndex(of: "*") else {
            return false
        }
        let body = String(trimmed[trimmed.index(after: trimmed.startIndex)..<starIdx])
        let hexPart = String(trimmed[trimmed.index(after: starIdx)...])
        guard hexPart.count == 2, let expected = UInt8(hexPart, radix: 16) else {
            return false
        }
        return checksum(for: body) == expected
    }

    public static func formatCoordinate(_ value: Double, isLatitude: Bool) throws -> (String, String) {
        let limit = isLatitude ? 90.0 : 180.0
        guard value.isFinite, abs(value) <= limit else {
            throw NMEA0183Error.coordinateOutOfRange
        }
        let hemi = isLatitude ? (value >= 0 ? "N" : "S") : (value >= 0 ? "E" : "W")
        let av = abs(value)
        var degrees = Int(floor(av))
        var minutes = (av - Double(degrees)) * 60.0
        if minutes >= 59.99995 {
            degrees += 1
            minutes = 0.0
        }
        let formatted = isLatitude
            ? String(format: "%02d%07.4f", degrees, minutes)
            : String(format: "%03d%07.4f", degrees, minutes)
        return (formatted, hemi)
    }

    public static func utcTimestampStrings(for date: Date) -> (clock: String, ddmmyy: String) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        let centis = min(99, max(0, (comps.nanosecond ?? 0) / 10_000_000))
        let clock = String(
            format: "%02d%02d%02d.%02d",
            comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0, centis
        )
        let ddmmyy = String(
            format: "%02d%02d%02d",
            comps.day ?? 1, comps.month ?? 1, (comps.year ?? 2026) % 100
        )
        return (clock, ddmmyy)
    }

    public static func estimatedGeoidSeparation(latitude: Double, longitude: Double) -> Double {
        guard latitude.isFinite, longitude.isFinite else { return 0.0 }
        let clampedLat = min(90.0, max(-90.0, latitude))
        var wrappedLon = ((longitude + 180.0).truncatingRemainder(dividingBy: 360.0) + 360.0)
            .truncatingRemainder(dividingBy: 360.0) - 180.0
        if wrappedLon < -180.0 { wrappedLon = -180.0 }

        let rowPos = (90.0 - clampedLat) / 30.0
        let colPos = (wrappedLon + 180.0) / 30.0
        let r0 = min(5, max(0, Int(floor(rowPos))))
        let c0 = min(11, max(0, Int(floor(colPos))))
        let ty = rowPos - Double(r0)
        let tx = colPos - Double(c0)

        let top = egm96CoarseGrid[r0][c0] * (1.0 - tx) + egm96CoarseGrid[r0][c0 + 1] * tx
        let bot = egm96CoarseGrid[r0 + 1][c0] * (1.0 - tx) + egm96CoarseGrid[r0 + 1][c0 + 1] * tx
        return top * (1.0 - ty) + bot * ty
    }

    public static func locationSentences(
        for location: SimulatedTargetLocation,
        at date: Date = Date(),
        hdop: Double = 0.5,
        fixQuality: Int = 2,
        satellites: Int = 12,
        geoidSeparation: Double? = nil
    ) throws -> [UInt16: String] {
        let (lat, north) = try formatCoordinate(location.latitude, isLatitude: true)
        let (lon, east) = try formatCoordinate(location.longitude, isLatitude: false)
        let (clock, ddmmyy) = utcTimestampStrings(for: date)

        let safeQuality = max(0, min(8, fixQuality))
        let safeSatellites = max(0, min(12, satellites))
        let safeHDOP = hdop.isFinite ? max(0.1, hdop) : 0.5
        let safeAlt = location.altitude.isFinite ? min(50_000.0, max(-500.0, location.altitude)) : 10.0
        let geoid = geoidSeparation ?? estimatedGeoidSeparation(latitude: location.latitude, longitude: location.longitude)
        let safeGeoid = geoid.isFinite ? min(150.0, max(-150.0, geoid)) : 0.0
        let speedStr = String(format: "%.1f", max(0.0, location.speedKnots.isFinite ? location.speedKnots : 0.0))
        var courseNorm = location.courseDegrees.isFinite
            ? ((location.courseDegrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
            : 0.0
        if courseNorm >= 359.95 { courseNorm = 0.0 }
        let rmcStatus = safeQuality == 0 ? "V" : "A"
        let rmcMode = safeQuality == 0 ? "N" : (safeQuality == 2 ? "D" : "A")

        let gga = sentence(
            body: String(
                format: "GPGGA,%@,%@,%@,%@,%@,%d,%02d,%.1f,%.1f,M,%.1f,M,,",
                clock, lat, north, lon, east, safeQuality, safeSatellites, safeHDOP, safeAlt, safeGeoid
            )
        )
        let rmc = sentence(
            body: String(
                format: "GPRMC,%@,%@,%@,%@,%@,%@,%@,%.1f,%@,,,%@",
                clock, rmcStatus, lat, north, lon, east, speedStr, courseNorm, ddmmyy, rmcMode
            )
        )
        return [1: gga, 2: rmc]
    }

    public static func voidLocationSentences(at date: Date = Date()) -> [UInt16: String] {
        let (clock, ddmmyy) = utcTimestampStrings(for: date)
        let gga = sentence(body: "GPGGA,\(clock),0000.0000,N,00000.0000,E,0,00,99.9,0.0,M,0.0,M,,")
        let rmc = sentence(body: "GPRMC,\(clock),V,,,,,0.0,0.0,\(ddmmyy),,,N")
        return [1: gga, 2: rmc]
    }

    public static func locationMessage(sentences: [String]) throws -> LLIAP2Message {
        var body = Data()
        for item in sentences {
            guard let param = try? LLIAP2Parameter.encodeText(0, string: item) else {
                throw NMEA0183Error.coordinateOutOfRange
            }
            body.append(param)
        }
        return LLIAP2Message(identifier: 0xFFFB, body: body)
    }

    public static func identificationMessage(
        name: String = "LayLoc Virtual GPS",
        model: String = "LL-1",
        manufacturer: String = "LayLoc Lab",
        serialNumber: String = "LL-LOCAL-001",
        firmwareVersion: String = "1.0",
        hardwareVersion: String = "1"
    ) throws -> LLIAP2Message {
        var body = Data()
        let fields: [(UInt16, String)] = [
            (0, name), (1, model), (2, manufacturer),
            (3, serialNumber), (4, firmwareVersion), (5, hardwareVersion),
        ]
        for (id, value) in fields {
            guard let p = try? LLIAP2Parameter.encodeText(id, string: value) else {
                throw NMEA0183Error.coordinateOutOfRange
            }
            body.append(p)
        }
        body.append(LLIAP2Parameter.encode(6, data: Data([0xFF, 0xFB])))
        body.append(LLIAP2Parameter.encode(7, data: Data([0xFF, 0xFA, 0xFF, 0xFC])))
        body.append(LLIAP2Parameter.encode(8, data: Data([0x00])))
        body.append(LLIAP2Parameter.encode(9, data: Data([0x00, 0x00])))
        if let langEn = try? LLIAP2Parameter.encodeText(12, string: "en") { body.append(langEn) }
        if let suppEn = try? LLIAP2Parameter.encodeText(13, string: "en") { body.append(suppEn) }

        var transportComp = Data()
        transportComp.append(LLIAP2Parameter.encode(0, data: Data([0x00, 0x00])))
        if let tName = try? LLIAP2Parameter.encodeText(1, string: "Location Transport") {
            transportComp.append(tName)
        }
        transportComp.append(LLIAP2Parameter.encode(2, data: Data()))
        body.append(LLIAP2Parameter.encode(16, data: transportComp))

        var locComp = Data()
        locComp.append(LLIAP2Parameter.encode(0, data: Data([0x00, 0x00])))
        if let gpsName = try? LLIAP2Parameter.encodeText(1, string: "GPS") {
            locComp.append(gpsName)
        }
        locComp.append(LLIAP2Parameter.encode(17, data: Data()))
        locComp.append(LLIAP2Parameter.encode(18, data: Data()))
        body.append(LLIAP2Parameter.encode(22, data: locComp))

        return LLIAP2Message(identifier: 0x1D01, body: body)
    }
}
