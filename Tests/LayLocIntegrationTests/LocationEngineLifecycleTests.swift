// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import SwiftUI
import XCTest
@testable import LayLoc

@MainActor
final class LocationEngineLifecycleTests: XCTestCase {
    func testPluggableEngineStartSwitchUpdateStopRestoreAndWeakDealloc() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LayLocInteg-\(UUID().uuidString)")
        let storage = LocalStorageManager(directory: tempDir)
        let logger = StructuredLogger(persistToDisk: false)
        let permission = PermissionManager()
        let observer = CoreLocationObserver()
        let bg = BackgroundSessionManager(storage: storage)
        let history = HistoryRepository(storage: storage)

        let gpx = CoreLocationGPXEngine()
        let mfi = MFiVirtualAccessoryEngine(credentialProvider: MFiCredentialProvider(vault: InMemoryTestVault()))
        let registry = LocationEngineRegistry(engines: [gpx, mfi])

        weak var weakCoord: LocationEngineCoordinator?
        do {
            let coord = LocationEngineCoordinator(
                registry: registry,
                observer: observer,
                backgroundManager: bg,
                permissionManager: permission,
                logger: logger,
                historyRepository: history
            )
            weakCoord = coord

            coord.selectedEngineKind = .coreLocationGPX
            await coord.startFixedSimulation()
            XCTAssertTrue(coord.engineState.isRunning)

            // Rapidly switch targets
            coord.setTargetCoordinate(latitude: 31.235, longitude: 121.480)
            coord.setTargetCoordinate(latitude: 35.6762, longitude: 139.6503)

            // Simulate background -> active lifecycle
            coord.handleScenePhaseChanged(.background)
            XCTAssertNotNil(bg.interruptedSnapshot)
            coord.handleScenePhaseChanged(.active)

            // Stop & restore
            await coord.stopAndRestoreRealLocation()
            XCTAssertEqual(coord.engineState, .idle)
            XCTAssertNil(bg.interruptedSnapshot)

            // Missing MFi credentials must fail cleanly with LL-MFI-001
            coord.selectedEngineKind = .mfiVirtualAccessory
            await coord.startFixedSimulation()
            if case .failed(let err) = coord.engineState {
                XCTAssertEqual(err.code, "LL-MFI-001")
            } else {
                XCTFail("Expected structured missingMFiCredentials error")
            }
        }

        // Verify no retain cycles / memory leaks once scoped reference exits
        await Task.yield()
        XCTAssertNil(weakCoord)
    }
}

private final class InMemoryTestVault: SecretVaultProtocol, @unchecked Sendable {
    private var map: [String: Data] = [:]
    func save(data: Data, account: String) throws { map[account] = data }
    func load(account: String) throws -> Data? { map[account] }
    func delete(account: String) throws { map.removeValue(forKey: account) }
}
