// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest
@testable import LayLoc

@MainActor
final class RouteStorageSecurityTests: XCTestCase {
    func testGPXRoundtripAndTrajectoryModes() throws {
        let pts = [
            RouteWaypoint(latitude: 31.2300, longitude: 121.4700, altitude: 10.0, name: "A"),
            RouteWaypoint(latitude: 31.2300, longitude: 121.4800, altitude: 20.0, name: "B"),
        ]
        let route = SavedRoute(name: "UnitTestRoute", points: pts)
        let data = try GPXCodec.export(route: route)
        let parsed = try GPXCodec.parse(data: data)
        XCTAssertEqual(parsed.points.count, 2)
        XCTAssertEqual(parsed.name, "UnitTestRoute")

        let engine = try XCTUnwrap(TrajectoryPlaybackEngine(points: pts, speedMps: 200.0, loopMode: .once))
        _ = engine.start()
        let mid = engine.advance(deltaTime: 2.0)
        XCTAssertGreaterThan(mid.progressFraction, 0.0)
        XCTAssertLessThan(mid.progressFraction, 1.0)
        engine.setPaused(true)
        let paused = engine.advance(deltaTime: 5.0)
        XCTAssertEqual(paused.currentLocation.latitude, mid.currentLocation.latitude, accuracy: 1e-9)
        XCTAssertEqual(paused.currentLocation.longitude, mid.currentLocation.longitude, accuracy: 1e-9)
        XCTAssertEqual(paused.currentLocation.altitude, mid.currentLocation.altitude, accuracy: 1e-9)
        XCTAssertEqual(paused.currentLocation.speedKnots, 0.0, accuracy: 1e-9)
        engine.setPaused(false)
        let finished = engine.advance(deltaTime: 20.0)
        XCTAssertEqual(finished.state, .completed)
    }

    func testJoystick360AndDistanceAccumulation() {
        let joy = JoystickController(initialLocation: SimulatedTargetLocation(latitude: 31.2304, longitude: 121.4737))
        joy.maxSpeedMps = 10.0
        joy.setVector(magnitude: 1.0, headingDegrees: 90.0)
        let next = joy.step(deltaTime: 5.0)
        XCTAssertEqual(joy.totalDistanceMeters, 50.0, accuracy: 0.01)
        XCTAssertGreaterThan(next.longitude, 121.4737)
        joy.stop()
        XCTAssertFalse(joy.isActive)
    }

    func testStorageBackupAndPrivacyRedaction() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LayLocTest-\(UUID().uuidString)")
        let storage = LocalStorageManager(directory: tempDir)
        let favRepo = FavoritesRepository(storage: storage)
        let place = FavoritePlace(name: "TestOffice", group: "QA", latitude: 31.2, longitude: 121.4)
        favRepo.upsert(place)

        let bundle = LayLocBackupBundle(favorites: favRepo.items, locationHistory: [], routeHistory: [])
        let encoded = try BackupManager.encodeBackup(bundle)
        let decoded = try BackupManager.decodeBackup(from: encoded)
        XCTAssertEqual(decoded.favorites.count, 1)
        XCTAssertEqual(favRepo.mergeImported(decoded.favorites), 0)

        let raw = "Bearer secret_token_xyz\n-----BEGIN PRIVATE KEY-----\nABC\n-----END PRIVATE KEY-----"
        let clean = PrivacyGuard.redactSensitiveText(raw)
        XCTAssertFalse(clean.contains("secret_token_xyz"))
        XCTAssertFalse(clean.contains("ABC"))
    }

    func testTrajectorySmoothTurnDecelerationAroundCorner() throws {
        // 3-point 90-degree L-shaped route (~50m east, then ~50m north)
        let corner = [
            RouteWaypoint(latitude: 31.23000, longitude: 121.47000, altitude: 10.0, name: "Start"),
            RouteWaypoint(latitude: 31.23000, longitude: 121.47052, altitude: 10.0, name: "Corner"),
            RouteWaypoint(latitude: 31.23045, longitude: 121.47052, altitude: 10.0, name: "End"),
        ]
        let engine = try XCTUnwrap(TrajectoryPlaybackEngine(points: corner, speedMps: 10.0, loopMode: .once))
        engine.smoothTurnsEnabled = true
        _ = engine.start()

        var observedCornerDecel = false
        var finalSnap = engine.snapshot()
        for _ in 0..<25 {
            finalSnap = engine.advance(deltaTime: 0.5)
            if engine.currentSpeedMps < 9.5 {
                XCTAssertGreaterThanOrEqual(engine.currentSpeedMps, 3.5)
                observedCornerDecel = true
            }
            if finalSnap.state == .completed {
                break
            }
        }
        XCTAssertTrue(observedCornerDecel, "Expected speed deceleration near the 90-degree corner")
        XCTAssertEqual(finalSnap.state, .completed)
    }
}
