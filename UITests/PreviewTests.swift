import XCTest

extension LightMaoUITests {
    func testMediaAndLongTextPreviews() async throws {
        try await pairWithFixture()
        tap("reply.files")
        tap("file.notes.txt")
        XCTAssertTrue(app.textViews["preview.text"].firstMatch.waitForExistence(timeout: 10))
        app.textViews["preview.text"].firstMatch.swipeUp()
        tap("close.sheet")

        tap("chat.history")
        tap("session.t2")
        XCTAssertTrue(app.staticTexts["图片、文档和媒体样片已整理好。"].waitForExistence(timeout: 6))
        let items = [("头像.png", "quicklook", "Image"), ("文档.pdf", "quicklook", "PDF"),
                     ("静音.wav", "audio", "Audio"), ("蓝色样片.mp4", "player", "Video")]
        for (name, type, screenshot) in items {
            tap("reply.files")
            let row = "file." + name
            if type == "player", screenshot == "Video", !app.buttons[row].waitForExistence(timeout: 3) {
                // The video generator is bundled with a built desktop.
                tap("close.sheet")
                break
            }
            tap(row)
            let viewer = app.descendants(matching: .any)["preview." + type].firstMatch
            XCTAssertTrue(viewer.waitForExistence(timeout: 8), "Reading " + name)
            try await Task.sleep(for: .milliseconds(900))
            capture("Preview-" + screenshot)
            if type == "audio" {
                tap("audio.play")
                let play = app.buttons["audio.play"].firstMatch
                XCTAssertTrue(play.wait(for: \.label, toEqual: "暂停", timeout: 3))
                let elapsed = app.staticTexts["audio.elapsed"].firstMatch
                XCTAssertTrue(elapsed.waitForExistence(timeout: 3))
                let advanced = expectation(for: NSPredicate(format: "label != '0:00'"), evaluatedWith: elapsed)
                await fulfillment(of: [advanced], timeout: 4)
                tap("audio.play")
                XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 2))
                // ±15 seconds must clamp to the bounds of the 12-second sample.
                tap("前进 15 秒")
                XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:12", timeout: 2))
                tap("后退 15 秒")
                XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:00", timeout: 2))
            }
            tap("close.sheet")
        }
    }

    func testHistorySearchLongTranscriptAndJumpToLatest() async throws {
        try await pairWithFixture()
        tap("chat.history")
        tap("session.more")
        XCTAssertTrue(app.buttons["session.t3"].waitForExistence(timeout: 6))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("预算")
        XCTAssertTrue(app.buttons["session.t1"].waitForNonExistence(timeout: 4))
        tap("session.t3")
        let last = app.staticTexts["预算明细第 25 项，已计入本次行程。"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        let visible = last.wait(for: \.isHittable, toEqual: true, timeout: 4)
        capture("Long-history")
        let composer = app.descendants(matching: .any)["chat.input"].firstMatch
        XCTAssertLessThanOrEqual(last.frame.maxY, composer.frame.minY)
        XCTAssertTrue(visible)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.79))
        middle.press(forDuration: 0.1, thenDragTo: end)
        capture("Scrolled-history")
        tap("chat.bottom")
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 4))
    }
}
