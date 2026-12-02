// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest

final class LayLocUITests: XCTestCase {
    func testTwoTabMinimalFlowAndPairingSheet() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.buttons["home.start_button"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["home.pair_button"].exists)

        // Verify joystick control is hidden
        XCTAssertFalse(app.buttons["360° Virtual Joystick"].exists)
        XCTAssertFalse(app.buttons["360° 虚拟摇杆"].exists)

        // Verify clean 2-tab shell on iPhone (Locate, Settings — Routes hidden)
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            XCTAssertEqual(tabBar.buttons.count, 2)
            for idx in 0..<2 {
                tabBar.buttons.element(boundBy: idx).tap()
            }
            tabBar.buttons.element(boundBy: 0).tap()
        }

        // Verify simplified PairingSheet (Import Pairing File + LocalDevVPN)
        app.buttons["home.pair_button"].tap()
        XCTAssertTrue(app.buttons["pair.import_button"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pair.test_vpn_button"].exists)
        app.buttons["pair.close_button"].tap()
    }
}
