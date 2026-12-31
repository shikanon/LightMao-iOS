import Foundation

enum LinkError: LocalizedError, Equatable {
    case invalidCode, invalidResponse, invalidCertificate, invalidEnvelope, expired
    case network, unavailable(Int), tooLarge, storage, message(String)

    var errorDescription: String? {
        switch self {
        case .invalidCode: "请使用电脑端「手机遥控」生成的完整配对码。"
        case .invalidResponse: "电脑返回的数据无法读取，请更新电脑端轻喵后重试。"
        case .invalidCertificate: "无法验证电脑证书，请检查系统时间并在电脑上重新开启配对。"
        case .invalidEnvelope: "无法验证电脑回复，请使用新的配对码。"
        case .expired: "配对码或连接已失效，请在电脑上重新开启配对。"
        case .network: "无法连接电脑，请检查网络和电脑的配对状态。"
        case .unavailable(409): "上一项请求仍在同步，请稍后刷新。"
        case .unavailable(410): "暂时联系不上电脑，请确认轻喵仍在运行。"
        case .unavailable: "电脑或中继暂时不可用，请稍后重试。"
        case .tooLarge: "内容超过手机可读取的大小，请在电脑上查看。"
        case .storage: "无法访问钥匙串。请解锁设备后重试。"
        case .message(let message): message
        }
    }

    var transient: Bool {
        switch self {
        case .network, .unavailable: true
        default: false
        }
    }

    var requiresPairing: Bool {
        switch self {
        case .expired, .invalidCertificate, .invalidEnvelope: true
        default: false
        }
    }
}

extension Error {
    var userMessage: String {
        (self as? LinkError)?.errorDescription ?? LinkError.network.localizedDescription
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func isHex(_ count: Int) -> Bool {
        utf8.count == count && utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    var hexBytes: Data? {
        guard isHex(64) else { return nil }
        var result = Data(capacity: 32)
        var iterator = utf8.makeIterator()
        func digit(_ c: UInt8) -> UInt8 { c <= 57 ? c - 48 : c - 87 }
        while let high = iterator.next(), let low = iterator.next() {
            result.append(digit(high) << 4 | digit(low))
        }
        return result
    }
}

struct LANAddress: Equatable, Sendable {
    let host: String
    let url: URL
    let fingerprint: Data

    init(_ address: String, fingerprint: String) throws {
        let parts = address.components(separatedBy: ":")
        guard parts.count == 2,
              let port = UInt16(parts[1]), port > 0, String(port) == parts[1],
              let pin = fingerprint.hexBytes
        else { throw LinkError.invalidCode }

        let octets = parts[0].components(separatedBy: ".")
        let values = octets.compactMap(UInt8.init)
        // Reject abbreviated, octal and integer spellings before URL parsing.
        guard octets.count == 4, values.map(String.init) == octets,
              values[0] == 10 || values[0] == 127 ||
              (values[0] == 192 && values[1] == 168) ||
              (values[0] == 172 && (16...31).contains(values[1])),
              let url = URL(string: "https://\(address)/v1")
        else { throw LinkError.invalidCode }
        self.url = url
        self.host = parts[0]
        self.fingerprint = pin
    }
}

enum Endpoint: Sendable, Equatable {
    case lan(address: LANAddress, token: String)
    case internet(peer: String, key: Data)

    init(code: String) throws {
        guard code.utf8.count <= 512 else { throw LinkError.invalidCode }
        let p = code.trimmed.components(separatedBy: "|")
        if p.count == 4, p[0] == "LM1", p[3].isHex(48) {
            self = .lan(address: try LANAddress(p[1], fingerprint: p[2]), token: p[3])
        } else if p.count == 3, p[0] == "LM2", p[1].isHex(64), let key = p[2].hexBytes {
            self = .internet(peer: p[1], key: key)
        } else {
            throw LinkError.invalidCode
        }
    }

    var lanAddress: LANAddress? {
        if case .lan(let address, _) = self { return address }
        return nil
    }
}

struct Position: Codable, Equatable, Sendable {
    let project: String
    let session: String
}

/// This is the only record that can be persisted. LAN credentials never leave memory.
struct SavedPair: Codable, Equatable, Sendable {
    let peer: String
    let key: Data
    let computer: String
    let until: Date
    var position: Position?

    func check(at now: Date = Date()) throws {
        guard peer.isHex(64), key.count == 32, !computer.isEmpty else { throw LinkError.invalidResponse }
        guard now < until else { throw LinkError.expired }
    }
}

protocol PairStore: Sendable {
    func load() throws -> SavedPair?
    func save(_ pair: SavedPair) throws
    func clear() throws
}

struct Desktop: Sendable {
    let computer: String
    let api: DesktopAPI
    var saved: SavedPair?
    var throughRelay: Bool { saved != nil }

    static func restore(pair: SavedPair, http: (any HTTPPosting)? = nil) throws -> Desktop {
        try pair.check()
        let end = Endpoint.internet(peer: pair.peer, key: pair.key)
        let wire = Wire(endpoint: end, deadline: pair.until, http: http ?? HTTPClient())
        return Desktop(computer: pair.computer, api: DesktopAPI(transport: wire), saved: pair)
    }

    static func pair(code: String, store: any PairStore, http: (any HTTPPosting)? = nil) async throws -> Desktop {
        let invitation = try Endpoint(code: code)
        let port = http ?? HTTPClient(address: invitation.lanAddress)
        let wire = Wire(endpoint: invitation, deadline: nil, http: port)
        let client = DesktopAPI(transport: wire)
        switch invitation {
        case .lan(let address, _):
            struct Reply: Decodable { let token, computer: String }
            let reply: Reply = try await client.call(.pair)
            guard reply.token.isHex(64), !reply.computer.isEmpty else { throw LinkError.invalidResponse }
            let live = Wire(endpoint: .lan(address: address, token: reply.token),
                            deadline: .now.addingTimeInterval(12 * 3600), http: port)
            return Desktop(computer: reply.computer, api: DesktopAPI(transport: live))
        case .internet(let peer, _):
            struct Reply: Decodable { let key, computer: String; let until: Int64 }
            let reply: Reply = try await client.call(.pair)
            guard let key = reply.key.hexBytes else { throw LinkError.invalidResponse }
            let record = SavedPair(peer: peer, key: key, computer: reply.computer,
                                   until: Date(timeIntervalSince1970: Double(reply.until) / 1000))
            let desktop = try restore(pair: record, http: port)
            do {
                try store.save(record)
            } catch {
                try? await desktop.api.disconnect()
                throw LinkError.storage
            }
            return desktop
        }
    }
}
