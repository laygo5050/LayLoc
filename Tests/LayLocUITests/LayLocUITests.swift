// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import XCTest

final class LayLocUITests: XCTestCase {
    func testFiveTabNavigationAndSimulationButtons() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.buttons["home.start_button"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["home.stop_button"].exists)

        // Verify tab bar items exist cleanly on iPhone
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            XCTAssertGreaterThanOrEqual(tabBar.buttons.count, 5)
            for idx in 0..<5 {
                tabBar.buttons.element(boundBy: idx).tap()
            }
        }
    }
}
