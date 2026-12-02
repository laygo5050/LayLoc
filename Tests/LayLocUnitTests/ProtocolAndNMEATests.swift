// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest
@testable import LayLoc

final class ProtocolAndNMEATests: XCTestCase {
    func testIAP2PacketEncodeDecodeAndChecksumRejection() throws {
        let pkt = LLIAP2Packet(
            flags: LLIAP2LinkFlags.ACK.rawValue,
            sequence: 19,
            acknowledgement: 4,
            session: 1,
            payload: Data([0x40, 0x40, 0x00, 0x06, 0xAA, 0x00])
        )
        let encoded = pkt.encode()
        let decoded = try LLIAP2Packet.decode(from: encoded)
        XCTAssertEqual(decoded.sequence, 19)
        XCTAssertEqual(decoded.acknowledgement, 4)

        var corrupted = encoded
        corrupted[corrupted.count - 1] ^= 0xFF
        XCTAssertThrowsError(try LLIAP2Packet.decode(from: corrupted))
    }

    func testNMEASentencesAndVoidTeardown() throws {
        let target = SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737, altitude: 18.0, speedKnots: 3.0, courseDegrees: 45.0)
        let map = try NMEA0183Generator.locationSentences(for: target)
        XCTAssertTrue(NMEA0183Generator.verifyChecksum(map[1] ?? ""))
        XCTAssertTrue(NMEA0183Generator.verifyChecksum(map[2] ?? ""))

        let voidMap = NMEA0183Generator.voidLocationSentences()
        XCTAssertTrue((voidMap[1] ?? "").contains(",0,00,99.9,"))
        XCTAssertTrue((voidMap[2] ?? "").contains(",V,,,,,"))
        XCTAssertTrue(NMEA0183Generator.verifyChecksum(voidMap[1] ?? ""))
        XCTAssertTrue(NMEA0183Generator.verifyChecksum(voidMap[2] ?? ""))
    }

    @MainActor
    func testLocalTunnelNativeRustLibraryLinkedAndRejectsInvalidPairing() {
        XCTAssertTrue(LocalTunnelDVTEngine.isNativeTunnelLinked)
        let res = LocalTunnelDVTEngine.validatePairingRecord(Data("invalid".utf8))
        XCTAssertFalse(res.ok)
    }

    @MainActor
    func testLocalTunnelAcceptsRemotePairingPlistFormat() throws {
        let dict: [String: Any] = [
            "public_key": Data(repeating: 0x11, count: 32),
            "private_key": Data(repeating: 0x22, count: 32),
            "identifier": "LayLoc-RP-Test-UUID",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let res = LocalTunnelDVTEngine.validatePairingRecord(plistData)
        XCTAssertTrue(res.ok, "Expected valid .rppairing plist to be accepted, got error: \(res.error ?? "nil")")
        XCTAssertEqual(res.mode, "remote_pairing")
        XCTAssertEqual(res.identifier, "LayLoc-RP-Test-UUID")
    }

    func testRemotePairingHostTargetDiscoveryDoesNotHang() async throws {
        let dict: [String: Any] = [
            "public_key": Data(repeating: 0x11, count: 32),
            "private_key": Data(repeating: 0x22, count: 32),
            "identifier": "LayLoc-RP-Test-UUID",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let target = await LocalTunnelDVTEngine.effectiveHostTarget(baseHostIP: "10.7.0.1", pairingData: plistData)
        XCTAssertTrue(target.hasPrefix("10.7.0.1"), "Expected resolved target to preserve base host IP, got \(target)")
    }

    func testLocalTunnelErrorCatalogClassifiesRustErrorCodes() {
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "VPN_OFF", detail: "d").code, "LL-TUNNEL-VPN")
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "DVT_UNAVAILABLE", detail: "d").code, "LL-TUNNEL-DDI")
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "RP_PAIR_VERIFY_FAILED", detail: "d").code, "LL-TUNNEL-PAIR")
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "TIMEOUT", detail: "d").code, "LL-TUNNEL-TIME")
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "SERVICE_UNAVAILABLE", detail: "d").code, "LL-TUNNEL-RP")
        XCTAssertEqual(DiagnosticErrorCatalog.localTunnelError(code: "SOMETHING_ELSE", detail: "d").code, "LL-TUNNEL-002")
    }
}
