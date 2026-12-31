import XCTest

@MainActor
final class LightMaoUITests: XCTestCase {
    var app: XCUIApplication!

    func launchClient() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
    }

    func tap(_ id: String, timeout: TimeInterval = 8) {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: timeout), "Missing button \(id)")
        element.tap()
    }

    func capture(_ name: String) {
        let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testPairingAndInvalidCode() throws {
        launchClient()
        XCTAssertTrue(app.buttons["pair.help"].waitForExistence(timeout: 6))
        capture("Pairing")
        tap("pair.help")
        XCTAssertTrue(app.staticTexts["开启配对"].waitForExistence(timeout: 4))
        capture("Help")
        tap("close.sheet")
        tap("pair.paste")
        let input = app.secureTextFields["pair.code"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("wrong-code")
        tap("pair.connect")
        XCTAssertTrue(app.staticTexts["code.error"].waitForExistence(timeout: 4))
        capture("Invalid-code")
        tap("close.sheet")
        tap("pair.scan")
        #if targetEnvironment(simulator)
        XCTAssertTrue(app.staticTexts["无法使用相机"].waitForExistence(timeout: 5))
        #endif
        tap("close.sheet")
        XCTAssertTrue(app.buttons["pair.photo"].exists)
    }
}

extension LightMaoUITests {
    func pairWithFixture() async throws {
        guard let port = ProcessInfo.processInfo.environment["LIGHTMAO_FIXTURE_PORT"].flatMap(UInt16.init) else {
            throw XCTSkip("通过 Scripts/test-bridge.sh 启动桌面联调服务。")
        }
        struct Invite: Decodable { let code: String }
        launchClient()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/lan")!)
        request.httpMethod = "POST"
        let (data, _) = try await URLSession.shared.data(for: request)
        let code = try JSONDecoder().decode(Invite.self, from: data).code
        tap("pair.paste")
        let input = app.secureTextFields["pair.code"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText(code)
        tap("pair.connect")
        XCTAssertTrue(app.buttons["chat.computer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["reply.files"].waitForExistence(timeout: 8))
    }

    func enter(_ text: String) {
        let composer = app.descendants(matching: .any)["chat.input"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText(text)
        tap("chat.send")
    }

    func testBrowseSendAnswerAndDisconnect() async throws {
        try await pairWithFixture()
        capture("Conversation")
        tap("reply.files")
        capture("File-list")
        tap("file.旅行清单.md")
        XCTAssertTrue(app.staticTexts["旅行清单"].waitForExistence(timeout: 6))
        capture("Preview")
        tap("close.sheet")
        tap("chat.history")
        XCTAssertTrue(app.buttons["session.new"].waitForExistence(timeout: 6))
        capture("History")
        tap("session.more")
        XCTAssertTrue(app.buttons["session.t3"].waitForExistence(timeout: 6))
        if app.buttons["close.sheet"].exists {
            tap("close.sheet")
            tap("chat.projects")
            XCTAssertTrue(app.buttons["project.studio"].waitForExistence(timeout: 6))
            capture("Projects")
            tap("project.studio")
        }
        tap("session.new")
        XCTAssertTrue(app.staticTexts["想让我帮你做什么？"].waitForExistence(timeout: 6))
        capture("New-session")
        enter("帮我规划周末行程")
        XCTAssertTrue(app.buttons["choice.2"].waitForExistence(timeout: 8))
        tap("choice.2")
        XCTAssertTrue(app.buttons["choice.confirm"].wait(for: \.isEnabled, toEqual: true, timeout: 2))
        capture("Decision")
        tap("choice.confirm")
        XCTAssertTrue(app.staticTexts["已选择：深度游。"].waitForExistence(timeout: 8))
        capture("Answer")
        enter("stop")
        tap("chat.stop")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        tap("chat.stop.confirm")
        XCTAssertTrue(app.staticTexts["任务已停止"].waitForExistence(timeout: 6))
        tap("chat.computer")
        capture("Connection")
        tap("断开连接")
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        tap("disconnect.confirm")
        XCTAssertTrue(app.buttons["pair.scan"].waitForExistence(timeout: 6))
    }
}

extension LightMaoUITests {
    private func auditCurrentScreen() throws {
        continueAfterFailure = true
        // The clipping pass temporarily changes Dynamic Type. Check contrast
        // and hit regions before rows move during that layout change.
        try app.performAccessibilityAudit(for: [.contrast, .hitRegion, .sufficientElementDescription, .trait])
        try app.performAccessibilityAudit(for: .textClipped)
    }

    func testPairingAccessibility() throws {
        launchClient()
        XCTAssertTrue(app.buttons["pair.scan"].waitForExistence(timeout: 6))
        try auditCurrentScreen()
    }

    func testConversationAccessibility() async throws {
        try await pairWithFixture()
        capture("Conversation-accessibility")
        try auditCurrentScreen()
    }
}
