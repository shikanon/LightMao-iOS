import Foundation

struct DesktopAPI: Sendable {
    let transport: any CommandTransport

    func call<T: Decodable & Sendable>(_ action: Action, _ fields: [String: String] = [:]) async throws -> T {
        let raw = try await transport.request(action, fields: fields)
        guard let decoded = try? JSONDecoder().decode(T.self, from: raw) else {
            throw LinkError.invalidResponse
        }
        return decoded
    }

    func projects() async throws -> ProjectList {
        try await call(.projects)
    }

    func sessions(project: String, cursor: String = "") async throws -> SessionPage {
        try await call(.sessions, ["project": project, "cursor": cursor])
    }

    func create(project: String) async throws -> String {
        struct Result: Decodable { let id: String }
        let response: Result = try await call(.create, ["project": project])
        guard !response.id.isEmpty else { throw LinkError.invalidResponse }
        return response.id
    }

    /// A nil snapshot is a successful conditional read, never a cleared chat.
    func view(session: String, version: String = "") async throws -> Snapshot? {
        struct Unchanged: Decodable { let unchanged: Bool }
        let raw = try await transport.request(.view, fields: [
            "session": session, "version": version, "decisions": "1", "files": "1"
        ])
        let decoder = JSONDecoder()
        if !version.isEmpty, (try? decoder.decode(Unchanged.self, from: raw))?.unchanged == true { return nil }
        guard let view = try? decoder.decode(Snapshot.self, from: raw) else { throw LinkError.invalidResponse }
        return view
    }

    func send(session: String, prompt: String, upload: String?) async throws -> String {
        guard (1...16000).contains(prompt.trimmed.utf16.count) else {
            throw LinkError.message("请输入 1 至 16000 字的消息。")
        }
        struct Result: Decodable { let run: String }
        var fields = ["session": session, "prompt": prompt.trimmed]
        fields["upload"] = upload
        let result: Result = try await call(.send, fields)
        guard !result.run.isEmpty else { throw LinkError.invalidResponse }
        return result.run
    }

    private struct Confirmation: Decodable { let ok: Bool }

    func answer(session: String, run: String, decision: Decision, answer: Decision.Answer) async throws {
        var fields = try decision.fields(for: answer)
        fields["session"] = session
        fields["run"] = run
        fields["id"] = decision.id
        let result: Confirmation = try await call(.decision, fields)
        guard result.ok else { throw LinkError.invalidResponse }
    }

    func stop(run: String) async throws {
        let result: Confirmation = try await call(.stop, ["run": run])
        guard result.ok else { throw LinkError.invalidResponse }
    }

    func disconnect() async throws {
        _ = try await transport.request(.disconnect, fields: [:])
    }
}
