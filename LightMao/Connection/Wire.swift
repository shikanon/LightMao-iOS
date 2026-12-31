import CryptoKit
import Foundation

enum Action: String, Sendable {
    case pair, projects, sessions, create, view, send, stop, decision, upload, preview, voice, disconnect
    var reading: Bool { self == .projects || self == .sessions || self == .view }
}

protocol CommandTransport: Sendable {
    func request(_ action: Action, fields: [String: String]) async throws -> Data
}

enum RelayEnvelope {
    // CryptoKit's combined representation is the desktop's nonce | ciphertext | tag.
    static func seal(_ data: Data, key: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: Data("LM2/request".utf8))
        guard let wire = box.combined else { throw LinkError.invalidEnvelope }
        return wire
    }

    static func open(_ response: Data, key: Data, request: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: response)
            let aad = Data("LM2/response".utf8) + request.prefix(12)
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
        } catch {
            throw LinkError.invalidEnvelope
        }
    }
}

/// Both desktop bridges allow only one pending request. Actor isolation alone
/// would allow the next call to start during the previous network await.
actor Wire: CommandTransport {
    static let service = URL(string: "https://lightmao.tensorbytes.com/phone/v2/call")!

    let endpoint: Endpoint
    let deadline: Date?
    private let http: any HTTPPosting
    private var busy = false
    private var queue: [CheckedContinuation<Void, Never>] = []

    init(endpoint: Endpoint, deadline: Date?, http: any HTTPPosting) {
        self.endpoint = endpoint
        self.deadline = deadline
        self.http = http
    }

    func request(_ action: Action, fields: [String: String]) async throws -> Data {
        if busy {
            await withCheckedContinuation { queue.append($0) }
        }
        busy = true
        defer {
            if queue.isEmpty { busy = false } else { queue.removeFirst().resume() }
        }
        try Task.checkCancellation()
        let now = Date()
        if let deadline, now >= deadline { throw LinkError.expired }
        let address = endpoint.lanAddress
        var request = URLRequest(url: address?.url ?? Self.service)
        request.httpMethod = "POST"
        request.timeoutInterval = action.reading ? 10 : 32
        var payload: [String: Any] = fields
        payload["action"] = action.rawValue

        let bearer: String
        let body: Data
        switch endpoint {
        case .lan(_, let token):
            bearer = token
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            body = try JSONSerialization.data(withJSONObject: payload, options: .withoutEscapingSlashes)
        case .internet(let peer, let key):
            bearer = peer
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            payload["time"] = Int64(now.timeIntervalSince1970 * 1000)
            let data = try JSONSerialization.data(withJSONObject: payload, options: .withoutEscapingSlashes)
            body = try RelayEnvelope.seal(data, key: key)
        }

        guard body.count <= 100_000 else { throw LinkError.tooLarge }
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        let reply: HTTPReply
        do {
            reply = try await http.post(request)
        } catch {
            try Task.checkCancellation()
            if let error = error as? LinkError { throw error }
            if let error = error as? URLError {
                switch error.code {
                case .cancelled, .userCancelledAuthentication, .serverCertificateUntrusted,
                     .secureConnectionFailed, .serverCertificateHasBadDate,
                     .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                    throw LinkError.invalidCertificate
                default: break
                }
            }
            throw LinkError.network
        }
        try Task.checkCancellation()
        switch reply.status {
        case 401, 403: throw LinkError.expired
        case 410 where action == .pair: throw LinkError.expired
        case 408, 409, 410, 429, 500...599: throw LinkError.unavailable(reply.status)
        case 413: throw LinkError.tooLarge
        case 200: break
        case 400 where address != nil: break
        default: throw LinkError.message("请求未完成（\(reply.status)），请检查连接。")
        }
        let result: Data
        switch endpoint {
        case .lan: result = reply.data
        case .internet(_, let key):
            result = try RelayEnvelope.open(reply.data, key: key, request: body)
        }
        struct Failure: Decodable { let error: String }
        if let failure = try? JSONDecoder().decode(Failure.self, from: result) {
            throw LinkError.message(String(failure.error.prefix(500)))
        }
        guard reply.status == 200 else { throw LinkError.invalidResponse }
        return result
    }
}
