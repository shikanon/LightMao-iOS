import XCTest

extension LightMaoUITests {
    func testPhotoPairingAndAttachments() async throws {
        guard ProcessInfo.processInfo.environment["LIGHTMAO_TEST_ALBUM"] == "1" else {
            throw XCTSkip("需要带有合成配对截图的独立测试相册。")
        }
        launchClient()
        tap("pair.photo")
        let photos = app.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 20))
        photos.firstMatch.tap()
        XCTAssertTrue(app.buttons["reply.files"].waitForExistence(timeout: 10))
        tap("chat.attach")
        tap("照片与视频")
        let logo = photos.element(boundBy: 1)
        XCTAssertTrue(logo.waitForExistence(timeout: 20))
        logo.tap()
        tap("Add")
        let remove = app.buttons["attachment.remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 20))
        XCTAssertTrue(remove.label.contains("轻喵头像"))
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
        tap("chat.history")
        tap("session.new")
        XCTAssertTrue(app.staticTexts["想让我帮你做什么？"].waitForExistence(timeout: 6))
        XCTAssertFalse(remove.exists)
        tap("chat.history")
        tap("session.t1")
        XCTAssertTrue(remove.waitForExistence(timeout: 6))
        capture("Attachment")
        tap("chat.send")
        tap("choice.-1")
        let custom = app.descendants(matching: .any)["choice.custom"].firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: 6))
        custom.tap()
        custom.typeText("慢慢逛老街")
        tap("choice.confirm")
        XCTAssertTrue(app.staticTexts["已选择：慢慢逛老街。"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["请查看附件。"].exists)
        XCTAssertFalse(remove.exists)
        capture("Custom-answer")
    }
}

extension LightMaoUITests {
    func testMicrophoneDenialAndDocumentPickerCancellation() async throws {
        guard ProcessInfo.processInfo.environment["LIGHTMAO_TEST_ALBUM"] == "1" else {
            throw XCTSkip("权限测试只在新建的临时模拟器上运行。")
        }
        try await pairWithFixture()
        tap("chat.voice")
        tap("语音输入")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = system.alerts.buttons.matching(NSPredicate(
            format: "label IN %@", ["不允许", "Don’t Allow", "Don't Allow"]
        )).firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 8))
        deny.tap()
        XCTAssertTrue(app.buttons["打开设置"].waitForExistence(timeout: 6))
        capture("Microphone-denied")
        tap("取消")
        tap("chat.attach")
        tap("浏览文件")
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 12))
        cancel.tap()
        XCTAssertTrue(app.buttons["chat.attach"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["attachment.remove"].exists)
        XCTAssertFalse(app.buttons["chat.send"].exists)
    }
}
