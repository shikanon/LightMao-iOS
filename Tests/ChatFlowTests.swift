import XCTest
@testable import LightMao

@MainActor
final class ChatFlowTests: XCTestCase {
    private func waitUntil(_ description: String, _ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(8)
        while !predicate(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        if !predicate() { throw LinkError.message(description) }
    }

    func testRelayDraftsCreateUploadPreviewAnswerAndStop() async throws {
        let invite = try await TestInvitation.fetch("internet")
        let store = KeychainStore(service: UUID().uuidString)
        defer { try? store.clear() }
        let desktop = try await Desktop.pair(code: invite.code, store: store, http: Loopback(url: invite.relay))
        let chat = ChatStore(desktop: desktop, store: store)
        defer { chat.close() }
        chat.start()
        try await waitUntil("Initial read") { chat.ready }
        XCTAssertEqual(chat.target?.session, "t1")
        XCTAssertEqual(try store.load()?.position?.session, "t1")
        let project = try XCTUnwrap(chat.target?.project)
        let other = Project(id: "empty", name: "灵感笔记")
        let message = try XCTUnwrap(chat.snapshot?.messages.last)
        let preview = try XCTUnwrap(PreviewItem(session: "t1", message: message, path: "docs/notes.txt"))
        XCTAssertNil(PreviewItem(session: "t1", message: message, path: "other.txt"))
        let file = try await chat.api.preview(preview) { _ in }
        XCTAssertEqual(try Data(contentsOf: file.url), Data(String(repeating: "LightMao ", count: 190000).utf8))
        chat.draft.text = "旅行计划"
        chat.select(other, session: nil)
        chat.draft.text = "灵感"
        chat.select(project, session: nil)
        chat.draft.text = "出发前的准备"
        chat.draft.files = [file]
        chat.select(project, session: "t1")
        XCTAssertEqual(chat.draft.text, "旅行计划")
        XCTAssertTrue(chat.draft.files.isEmpty)
        chat.select(other, session: nil)
        XCTAssertEqual(chat.draft.text, "灵感")
        chat.select(project, session: nil)
        XCTAssertEqual(chat.draft.text, "出发前的准备")
        XCTAssertEqual(chat.draft.files.map(\.id), [file.id])
        let before = try await chat.api.sessions(project: project.id)
        XCTAssertEqual(before.sessions.count, 2)
        let more = try await chat.api.sessions(project: project.id, cursor: try XCTUnwrap(before.cursor))
        XCTAssertEqual(more.sessions.first?.id, "t3")
        chat.send()
        chat.send()
        try await waitUntil("Decision after attachment") { chat.snapshot?.decision != nil && chat.operation == nil }
        let answers = try XCTUnwrap(chat.snapshot?.decision)
        let firstRun = try XCTUnwrap(chat.run)
        let firstSession = try XCTUnwrap(chat.target?.session)
        XCTAssertEqual(chat.snapshot?.messages.first?.attachments, 1)
        XCTAssertTrue(chat.draft.isEmpty)
        XCTAssertEqual(answers.choices.map(\.id), [0, 2])
        XCTAssertEqual(try store.load()?.position?.session, firstSession)
        let after = try await chat.api.sessions(project: project.id)
        XCTAssertEqual(after.sessions.count, 3)
        chat.answer(.option(2), to: answers, run: firstRun)
        chat.answer(.option(0), to: answers, run: firstRun)
        try await waitUntil("First answer") { chat.run == nil }
        XCTAssertTrue(chat.snapshot?.messages.last?.text.contains("深度游") == true)
        chat.draft.text = "提供更多选择"
        chat.send()
        try await waitUntil("Second question") { chat.snapshot?.decision != nil }
        chat.answer(.custom("过期"), to: answers, run: firstRun)
        XCTAssertNil(chat.operation)
        chat.answer(.custom("安静的海边"), to: try XCTUnwrap(chat.snapshot?.decision), run: try XCTUnwrap(chat.run))
        try await waitUntil("Second answer") { chat.run == nil }
        XCTAssertTrue(chat.snapshot?.messages.last?.text.contains("安静的海边") == true)
        chat.draft.text = "stop"
        chat.send()
        try await waitUntil("Running") { chat.run != nil }
        chat.draft.text = "下一条"
        XCTAssertFalse(chat.canSend)
        chat.stop(expectedRun: firstRun)
        XCTAssertNil(chat.operation)
        chat.stop(expectedRun: try XCTUnwrap(chat.run))
        try await waitUntil("Cancelled") { chat.snapshot?.status == "cancelled" }
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(chat.draft.text, "下一条")
        try await chat.api.disconnect()
    }

    func testCancelledUploadKeepsDraftAndNeverSends() async throws {
        let transport = StubTransport()
        let desktop = Desktop(computer: "test", api: DesktopAPI(transport: transport))
        let chat = ChatStore(desktop: desktop, store: KeychainStore(service: UUID().uuidString))
        defer { chat.close() }
        chat.start()
        try await waitUntil("First read") { chat.ready }
        let project = try XCTUnwrap(chat.target?.project)
        chat.select(project, session: nil)
        chat.draft.text = "图片"
        let file = try LocalFile(name: "照片.png", size: 1000)
        try Data(repeating: 255, count: 1000).write(to: file.url)
        chat.draft.files = [file]
        chat.send()
        try await waitUntil("Uploading") { chat.operation == .uploading }
        chat.select(Project(id: "other", name: "other"), session: nil)
        chat.cancelUpload()
        try await waitUntil("Upload cancelled") { chat.operation == nil && chat.ready }
        XCTAssertEqual(chat.draft.files.count, 1)
        XCTAssertEqual(chat.draft.text, "图片")
        XCTAssertEqual(chat.target?.session, "new")
        XCTAssertEqual(chat.target?.project.id, project.id)
        let actions = await transport.actions
        XCTAssertFalse(actions.contains(.send))
    }

    func testLostAcknowledgementDoesNotReplayWrite() async throws {
        let transport = StubTransport()
        let chat = ChatStore(desktop: Desktop(computer: "test", api: DesktopAPI(transport: transport)),
                             store: KeychainStore(service: UUID().uuidString))
        defer { chat.close() }
        chat.start()
        try await waitUntil("First view") { chat.ready }
        chat.draft.text = "只发一次"
        chat.send()
        try await waitUntil("Reconciled") {
            chat.operation == nil && !chat.needsRefresh && chat.notice != nil
        }
        let actions = await transport.actions
        XCTAssertEqual(actions, [.projects, .sessions, .view, .send, .view])
        XCTAssertEqual(chat.draft.text, "只发一次")
    }
}

private actor StubTransport: CommandTransport {
    private(set) var actions = [Action]()

    func request(_ action: Action, fields: [String: String]) async throws -> Data {
        actions.append(action)
        switch action {
        case .projects: return Data(#"{"mobileMedia":true,"projects":[{"id":"p","name":"项目"}]}"#.utf8)
        case .sessions: return Data(#"{"sessions":[{"id":"s","title":"标题"}]}"#.utf8)
        case .view: return Data(#"{"title":"标题","status":"completed","messages":[],"run":""}"#.utf8)
        case .create: return Data(#"{"id":"new"}"#.utf8)
        case .upload: try await Task.sleep(for: .seconds(20)); throw LinkError.invalidResponse
        default: throw LinkError.network
        }
    }
}
