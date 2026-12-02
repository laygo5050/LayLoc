// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest

final class LayLocUITests: XCTestCase {
    func testThreeTabMinimalFlowAndPrimaryControls() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.buttons["home.start_button"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["home.pair_button"].exists)

        // Verify clean 3-tab shell on iPhone (Locate, Routes, Settings)
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            XCTAssertEqual(tabBar.buttons.count, 3)
            for idx in 0..<3 {
                tabBar.buttons.element(boundBy: idx).tap()
            }
        }
    }
}
