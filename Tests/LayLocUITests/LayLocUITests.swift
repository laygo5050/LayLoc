// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest

final class LayLocUITests: XCTestCase {
    func testTwoTabMinimalFlowAndPairingSheet() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.buttons["home.start_button"].waitForExistence(timeout: 15))
        let pairButton = app.buttons["home.pair_button"]
        XCTAssertTrue(pairButton.exists)

        // Verify joystick control is hidden
        XCTAssertFalse(app.buttons["360° Virtual Joystick"].exists)
        XCTAssertFalse(app.buttons["360° 虚拟摇杆"].exists)

        // Verify simplified PairingSheet (Import Pairing File + LocalDevVPN)
        pairButton.tap()
        XCTAssertTrue(app.buttons["pair.import_button"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["pair.test_vpn_button"].exists)
        let closeButton = app.buttons["pair.close_button"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        closeButton.tap()
        XCTAssertTrue(app.buttons["home.start_button"].waitForExistence(timeout: 10))

        // Verify clean 2-tab shell on iPhone (Locate, Settings — Routes hidden)
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            XCTAssertEqual(tabBar.buttons.count, 2)
            for idx in 0..<2 {
                tabBar.buttons.element(boundBy: idx).tap()
            }
        }
    }
}
