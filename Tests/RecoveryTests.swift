import XCTest
@testable import LightMao

@MainActor
final class RecoveryTests: XCTestCase {
    private let store = KeychainStore(service: UUID().uuidString)

    private func waitUntil(_ label: String, _ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw LinkError.message(label)
    }

    private func makeChat(_ source: ControlledDesktop) -> ChatStore {
        ChatStore(desktop: Desktop(computer: "测试电脑", api: DesktopAPI(transport: source)), store: store)
    }

    func testRetryPreservesSnapshotAndStopsInBackgroundAndOnRevocation() async throws {
        let source = ControlledDesktop()
        let chat = makeChat(source)
        defer { chat.close() }
        chat.start()
        try await waitUntil("Initial session") { chat.ready }
        chat.draft.text = "暂存"
        await source.failNextView(.unavailable(503))
        chat.refresh()
        try await waitUntil("Offline") { chat.readError == .unavailable(503) }
        XCTAssertEqual(chat.snapshot?.title, "s")
        let failedCalls = await source.views
        try await waitUntil("Read should recover automatically") { chat.readError == nil }
        let recoveredCalls = await source.views
        XCTAssertEqual(recoveredCalls, failedCalls + 1)
        XCTAssertEqual(chat.draft.text, "暂存")
        chat.setActive(false)
        chat.refresh()
        chat.setPaused(true)
        chat.setActive(true)
        try await Task.sleep(for: .milliseconds(100))
        let whilePreviewing = await source.views
        XCTAssertEqual(whilePreviewing, recoveredCalls)
        await source.failNextView(.expired)
        chat.setPaused(false)
        try await waitUntil("Invalidated") { chat.readError == .expired }
        XCTAssertFalse(chat.canSend)
        XCTAssertFalse(chat.ready)
        chat.send()
        chat.select(Project(id: "p2", name: "另一个项目"), session: nil)
        chat.refresh()
        try await Task.sleep(for: .milliseconds(80))
        let finalCount = await source.views
        let writes = await source.writes
        XCTAssertEqual(finalCount, recoveredCalls + 1)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(chat.target?.session, "s")
        XCTAssertEqual(chat.draft.text, "暂存")
    }

    func testOldSessionResponseCannotOverwriteNewSessionOrDraft() async throws {
        let source = ControlledDesktop()
        let chat = makeChat(source)
        defer { chat.close() }
        chat.start()
        try await waitUntil("Initial session") { chat.ready }
        let project = try XCTUnwrap(chat.target?.project)
        chat.draft.text = "原会话"
        chat.select(project, session: "slow")
        try await waitUntil("Delayed response enqueued") { await source.hasPendingResponse }
        chat.draft.text = "稍后返回的会话"
        chat.select(project, session: "new")
        chat.draft.text = "当前会话"
        try await waitUntil("Latest session") { chat.snapshot?.title == "new" }
        await source.deliverLateResponse()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(chat.target?.session, "new")
        XCTAssertEqual(chat.title, "new")
        XCTAssertEqual(chat.draft.text, "当前会话")
        chat.select(project, session: "s")
        XCTAssertEqual(chat.draft.text, "原会话")
        chat.close()
        XCTAssertNil(chat.target)
        XCTAssertNil(chat.snapshot)
        XCTAssertTrue(chat.draft.isEmpty)
    }

    func testDeletedSavedSessionFallsBackToFirstAvailableOnRelay() async throws {
        let invite = try await TestInvitation.fetch("internet")
        defer { try? store.clear() }
        let relay = Loopback(url: invite.relay)
        let paired = try await Desktop.pair(code: invite.code, store: store, http: relay)
        var record = try XCTUnwrap(paired.saved)
        record.position = Position(project: "travel", session: "missing")
        try store.save(record)
        let restored = try Desktop.restore(pair: XCTUnwrap(store.load()), http: relay)
        let chat = ChatStore(desktop: restored, store: store)
        defer { chat.close() }
        chat.start()
        try await waitUntil("Fallback to existing conversation") { chat.ready }
        XCTAssertEqual(chat.target?.session, "t1")
        XCTAssertEqual(try store.load()?.position, Position(project: "travel", session: "t1"))
        try await chat.api.disconnect()
    }

    func testRapidCancellationDoesNotLeaveAnHTTPReadWaiting() async throws {
        let invite = try await TestInvitation.fetch("lan")
        let desktop = try await Desktop.pair(code: invite.code, store: store)
        for _ in 0..<12 {
            let task = Task { try await desktop.api.projects() }
            await Task.yield()
            task.cancel()
            _ = await task.result
        }
        let list = try await desktop.api.projects()
        XCTAssertEqual(list.projects.count, 3)
        try await desktop.api.disconnect()
    }
}

private actor ControlledDesktop: CommandTransport {
    private(set) var views = 0
    private(set) var writes = 0
    private var nextError: LinkError?
    private var late: CheckedContinuation<Void, Never>?
    var hasPendingResponse: Bool { late != nil }

    func failNextView(_ error: LinkError) { nextError = error }

    func deliverLateResponse() {
        late?.resume()
        late = nil
    }

    func request(_ action: Action, fields: [String: String]) async throws -> Data {
        switch action {
        case .projects: return Data(#"{"projects":[{"id":"p","name":"项目"}]}"#.utf8)
        case .sessions: return Data(#"{"sessions":[{"id":"s","title":"第一条"}]}"#.utf8)
        case .view:
            views += 1
            if let error = nextError {
                nextError = nil
                throw error
            }
            let session = fields["session"] ?? ""
            if session == "slow" {
                // A transport may still deliver a response after its caller cancelled.
                await withCheckedContinuation { late = $0 }
            }
            return Data(#"{"title":"\#(session)","status":"completed","messages":[]}"#.utf8)
        default:
            writes += 1
            throw LinkError.invalidResponse
        }
    }
}
