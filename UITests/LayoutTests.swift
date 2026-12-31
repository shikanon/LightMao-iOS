import XCTest
import UIKit

extension LightMaoUITests {
    func testLargeTypeAndCompactLandscape() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        let language = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments = language + [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue
        ]
        app.launch()
        let paste = app.buttons["pair.paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 6))
        capture("Large-type")
        for _ in 0..<3 where !paste.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(paste.isHittable)
        tap("pair.paste")
        XCTAssertTrue(app.secureTextFields["pair.code"].waitForExistence(timeout: 5))
        tap("close.sheet")
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments = language
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        capture("Landscape")
        XCTAssertTrue(paste.isHittable)
        tap("pair.paste")
        XCTAssertTrue(app.secureTextFields["pair.code"].waitForExistence(timeout: 5))
        tap("close.sheet")
    }
}
