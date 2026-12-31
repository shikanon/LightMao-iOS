import XCTest
@testable import LightMao

/// Exercises the desktop settings renderer, TLS bridge, Agent, session DB,
/// attachment staging and logout. Only the provider and account are fixtures.
@MainActor
final class ElectronTests: XCTestCase {
    private struct Response: Decodable {
        var image: Data?
        var paired: Bool?
    }

    private func command(_ action: String) async throws -> Response {
        guard let port = ProcessInfo.processInfo.environment["LIGHTMAO_ELECTRON_PORT"].flatMap(UInt16.init) else {
            throw XCTSkip("使用 Scripts/test-bridge.sh --electron 运行完整桌面联调。")
        }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(action)"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func waitFor(_ api: DesktopAPI, _ session: String,
                         result: (Snapshot) -> Bool) async throws -> Snapshot {
        let deadline = Date().addingTimeInterval(45)
        repeat {
            if let view = try await api.view(session: session), result(view) { return view }
            try await Task.sleep(for: .milliseconds(300))
        } while Date() < deadline
        throw LinkError.message("等待桌面任务超时。")
    }

    func testElectronQRProjectsAgentAttachmentsDecisionsAndRevocation() async throws {
        let invitation = try await command("invitation")
        let code = try await PairingQR.fromPhoto(XCTUnwrap(invitation.image))
        let desktop = try await Desktop.pair(code: code, store: KeychainStore(service: UUID().uuidString))
        let status = try await command("status")
        XCTAssertTrue(status.paired == true)
        let api = desktop.api
        let list = try await api.projects()
        XCTAssertTrue(list.mobileMedia == true)
        let project = try XCTUnwrap(list.projects.first)
        let session = try await api.create(project: project.id)
        let page = try await api.sessions(project: project.id)
        XCTAssertTrue(page.sessions.contains { $0.id == session })

        let data = Data(String(repeating: "测试资料\n", count: 5100).utf8)
        XCTAssertGreaterThan(data.count, FileLimits.chunk)
        let file = try LocalFile(name: "计划.txt", size: data.count)
        try data.write(to: file.url)
        let token = try await api.upload(session: session, files: [file]) { _ in }
        for (number, answer) in [Decision.Answer.option(1), .custom("先建空目录，后续再决定")].enumerated() {
            let prompt = "请新建测试项目，先询问类型 \(number)"
            let run = try await api.send(session: session, prompt: prompt, upload: number == 0 ? token : nil)
            let view = try await waitFor(api, session) { $0.decision != nil || $0.run == nil }
            let decision = try XCTUnwrap(view.decision, view.failure ?? "没有收到提问")
            XCTAssertEqual(view.run, run)
            XCTAssertEqual(decision.question, "测试项目要创建成哪种类型？")
            XCTAssertEqual(decision.choices.map(\.label), ["空文件夹", "Python 项目", "Web 项目"])
            try await api.answer(session: session, run: run, decision: decision, answer: answer)
            let done = try await waitFor(api, session) { $0.run == nil }
            XCTAssertEqual(done.status, "completed", done.failure ?? "")
            XCTAssertNil(done.decision)
            let mine = done.messages.filter { $0.text == prompt }
            XCTAssertEqual(mine.count, 1)
            XCTAssertEqual(mine.first?.attachments, number == 0 ? 1 : 0)
            XCTAssertEqual(done.messages.last?.role, "assistant")
            XCTAssertFalse(done.messages.last?.text.isEmpty ?? true)
        }
        let logout = try await command("logout")
        XCTAssertFalse(logout.paired ?? true)
        do {
            _ = try await api.projects()
            XCTFail("Desktop sign-out did not revoke the phone")
        } catch {
            XCTAssertTrue(error as? LinkError == .expired || error as? LinkError == .network)
        }
    }
}
