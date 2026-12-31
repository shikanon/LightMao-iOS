import CryptoKit
import Foundation
import XCTest
@testable import LightMao

final class ProtocolTests: XCTestCase {
    private let pin = String(repeating: "ab", count: 32)
    private let token = String(repeating: "12", count: 24)

    func testParseInvitationsAndRejectUntrustedDestinations() throws {
        for host in ["127.0.0.1", "10.0.0.7", "172.16.1.2", "172.31.255.1", "192.168.4.2"] {
            let target = try Endpoint(code: " LM1|\(host):65535|\(pin)|\(token)\n")
            XCTAssertEqual(target.lanAddress?.url.absoluteString, "https://\(host):65535/v1")
            XCTAssertEqual(target.lanAddress?.fingerprint, Data(repeating: 0xab, count: 32))
        }
        for host in ["172.32.0.1", "172.15.255.255", "10.1.1.256", "example.org", "169.254.1.1",
                     "255.255.255.255", "1.1.1.1", "127.0.0.1@203.0.113.1", "192.168.0.1/path",
                     "192.168.1.01", "127.1", "0x7f000001", "2130706433", "127.0.0.1?url=http://any"] {
            XCTAssertThrowsError(try Endpoint(code: "LM1|\(host):443|\(pin)|\(token)"))
        }
        for port in ["0", "65536", "-1", "80/v1", "8080#end", "80:80", "", "+443", " 1"] {
            XCTAssertThrowsError(try Endpoint(code: "LM1|127.0.0.1:\(port)|\(pin)|\(token)"))
        }
        XCTAssertNoThrow(try Endpoint(code: "LM2|\(pin)|\(pin)"))
        for code in ["", "LM2||", "LM2|\(pin)|\(pin)|extra", "LM2|\(pin)|\(pin.uppercased())",
                     "LM1|127.0.0.1:1|\(pin)|\(pin)", "https://some-site.invalid", String(repeating: "a", count: 513)] {
            XCTAssertThrowsError(try Endpoint(code: code))
        }
    }

    func testAnswerIndexAndUTF16Limits() throws {
        let decision = Decision(id: "d", question: "选择", options: ["甲", "其他（请补充）", "乙", "Other (please specify)"])
        XCTAssertEqual(decision.choices.map(\.id), [0, 2])
        XCTAssertEqual(try decision.fields(for: .option(2)), ["index": "2"])
        XCTAssertEqual(try decision.fields(for: .custom("  稍后  ")), ["customText": "稍后"])
        XCTAssertThrowsError(try decision.fields(for: .option(1)))
        XCTAssertThrowsError(try decision.fields(for: .option(4)))
        XCTAssertThrowsError(try decision.fields(for: .custom("   ")))
        XCTAssertThrowsError(try decision.fields(for: .custom(String(repeating: "🙂", count: 2001))))
    }

    func testEnvelopeUsesRequestNonceAndRejectsUnrelatedResponse() throws {
        let bytes = Data(repeating: 9, count: 32)
        let key = SymmetricKey(data: bytes)
        let message = Data("消息".utf8)
        let first = try RelayEnvelope.seal(message, key: bytes)
        let second = try RelayEnvelope.seal(message, key: bytes)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.count, message.count + 28)
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: first), using: key, authenticating: Data("LM2/request".utf8))
        XCTAssertEqual(plain, message)
        let response = try XCTUnwrap(AES.GCM.seal(message, using: key, authenticating: Data("LM2/response".utf8) + first.prefix(12)).combined)
        XCTAssertEqual(try RelayEnvelope.open(response, key: bytes, request: first), message)
        XCTAssertThrowsError(try RelayEnvelope.open(response, key: bytes, request: second))
        XCTAssertThrowsError(try RelayEnvelope.open(Data(response.dropLast()), key: bytes, request: first))
    }

    func testDateAndKeychainLifecycle() throws {
        let store = KeychainStore(service: UUID().uuidString)
        defer { try? store.clear() }
        XCTAssertNil(try store.load())
        let pair = SavedPair(peer: pin, key: try XCTUnwrap(pin.hexBytes), computer: "测试电脑",
                             until: .now.addingTimeInterval(-1))
        XCTAssertThrowsError(try Desktop.restore(pair: pair))
        try store.save(pair)
        XCTAssertNil(try store.load())
        let current = SavedPair(peer: pin, key: pair.key, computer: "测试电脑", until: Date().addingTimeInterval(1000))
        try store.save(current)
        XCTAssertEqual(try store.load(), current)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testSnapshotsAllowMissingCapabilitiesOnLegacyDesktop() throws {
        let json = #"{"title":"Hello","status":"running","messages":[{"role":"assistant","text":"ok"}],"run":"r"}"#
        let view = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        XCTAssertFalse(view.supportsDecision)
        XCTAssertNil(view.mobileMedia)
        XCTAssertEqual(view.messages.first?.manifest, [])
        XCTAssertEqual(view.run, "r")
    }
}

@MainActor
final class WireTests: XCTestCase {
    func testRequestsStaySerializedAcrossActorSuspension() async throws {
        let spy = RequestSpy(status: 200)
        let wire = Wire(endpoint: .internet(peer: String(repeating: "a", count: 64),
                                            key: Data(repeating: 2, count: 32)), deadline: nil, http: spy)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    do {
                        _ = try await wire.request(.view, fields: ["session": "s"])
                        XCTFail("Invalid envelope accepted")
                    } catch LinkError.invalidEnvelope {}
                }
            }
            try await group.waitForAll()
        }
        let calls = await spy.requests
        let active = await spy.peak
        XCTAssertEqual(active, 1)
        XCTAssertEqual(calls.count, 6)
        XCTAssertTrue(calls.allSatisfy { $0.url == Wire.service && $0.httpMethod == "POST" })
    }

    func testExpiredRelayNeverSendsAndRetriesOnlyApplyToTransientReadFaults() async throws {
        let spy = RequestSpy(status: 410)
        let endpoint = Endpoint.internet(peer: String(repeating: "a", count: 64), key: Data(repeating: 2, count: 32))
        let expired = Wire(endpoint: endpoint, deadline: .distantPast, http: spy)
        let valid = Wire(endpoint: endpoint, deadline: .distantFuture, http: spy)
        do { _ = try await expired.request(.send, fields: [:]); XCTFail() }
        catch { XCTAssertEqual(error as? LinkError, .expired) }
        do { _ = try await valid.request(.pair, fields: [:]); XCTFail() }
        catch { XCTAssertEqual(error as? LinkError, .expired) }
        do { _ = try await valid.request(.view, fields: [:]); XCTFail() }
        catch { XCTAssertEqual(error as? LinkError, .unavailable(410)) }
        let calls = await spy.requests
        XCTAssertEqual(calls.count, 2)
        XCTAssertFalse(LinkError.expired.transient)
        XCTAssertTrue(LinkError.unavailable(410).transient)
    }
}

private actor RequestSpy: HTTPPosting {
    let status: Int
    var active = 0
    var peak = 0
    var requests = [URLRequest]()
    init(status: Int) { self.status = status }
    func post(_ request: URLRequest) async throws -> HTTPReply {
        active += 1
        defer { active -= 1 }
        peak = max(active, peak)
        requests.append(request)
        try await Task.sleep(for: .milliseconds(12))
        return HTTPReply(status: status, data: Data())
    }
}
