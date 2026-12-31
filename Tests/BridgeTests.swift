import Foundation
import XCTest
@testable import LightMao

struct TestInvitation: Decodable {
    let code: String
    let relay: URL

    static func fetch(_ route: String) async throws -> TestInvitation {
        guard let port = ProcessInfo.processInfo.environment["LIGHTMAO_FIXTURE_PORT"].flatMap(UInt16.init) else {
            throw XCTSkip("通过 Scripts/test-bridge.sh 启动桌面联调服务。")
        }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(route)"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

/// Only the test target can redirect encrypted requests to a local relay.
struct Loopback: HTTPPosting {
    let url: URL
    let client = HTTPClient()

    func post(_ request: URLRequest) async throws -> HTTPReply {
        guard request.url == Wire.service, url.host == "127.0.0.1" else { throw LinkError.invalidCode }
        var local = request
        local.url = url
        return try await client.post(local)
    }
}

@MainActor
final class BridgeTests: XCTestCase {
    func testLANPinAndOneTimePair() async throws {
        let invite = try await TestInvitation.fetch("lan")
        let store = KeychainStore(service: UUID().uuidString)
        defer { try? store.clear() }
        var parts = invite.code.components(separatedBy: "|")
        parts[2] = String(repeating: "0", count: 64)
        do {
            _ = try await Desktop.pair(code: parts.joined(separator: "|"), store: store)
            XCTFail("Wrong certificate should be rejected")
        } catch {
            XCTAssertEqual(error as? LinkError, .invalidCertificate)
        }
        let live = try await Desktop.pair(code: invite.code, store: store)
        XCTAssertFalse(live.throughRelay)
        XCTAssertNil(try store.load())
        do {
            _ = try await Desktop.pair(code: invite.code, store: store)
            XCTFail("A used invitation must not pair again")
        } catch {
            XCTAssertEqual(error as? LinkError, .expired)
        }
        let list = try await live.api.projects()
        XCTAssertEqual(list.projects.first?.id, "travel")
        try await live.api.disconnect()
    }

    func testRelayKeychainRestoreAndConditionalRead() async throws {
        let invite = try await TestInvitation.fetch("internet")
        let store = KeychainStore(service: UUID().uuidString)
        defer { try? store.clear() }
        let loop = Loopback(url: invite.relay)
        let live = try await Desktop.pair(code: invite.code, store: store, http: loop)
        XCTAssertTrue(live.throughRelay)
        var record = try XCTUnwrap(store.load())
        XCTAssertEqual(record, live.saved)
        record.position = Position(project: "travel", session: "t1")
        try store.save(record)
        let restored = try Desktop.restore(pair: XCTUnwrap(store.load()), http: loop)
        XCTAssertEqual(restored.saved?.position, record.position)
        let first = try await restored.api.view(session: "t1")
        let version = try XCTUnwrap(first?.version)
        let next = try await restored.api.view(session: "t1", version: version)
        XCTAssertNil(next)
        try await restored.api.disconnect()
        try store.clear()
        XCTAssertNil(try store.load())
    }
}
