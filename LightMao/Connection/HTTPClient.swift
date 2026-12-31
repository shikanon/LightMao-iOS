import CryptoKit
import Foundation
import Security

struct HTTPReply: Sendable {
    let status: Int
    let data: Data
}

protocol HTTPPosting: Sendable {
    func post(_ request: URLRequest) async throws -> HTTPReply
}

/// A private pool per pairing. Each request owns its bounded collector.
final class HTTPClient: HTTPPosting {
    private let session: URLSession

    init(address: LANAddress? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 40
        config.httpMaximumConnectionsPerHost = 1
        if address != nil { config.connectionProxyDictionary = [:] }
        session = URLSession(configuration: config, delegate: ServerTrust(address: address), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func post(_ request: URLRequest) async throws -> HTTPReply {
        let pending = PendingRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.start(session: session, request: request, completion: continuation)
            }
        } onCancel: {
            pending.cancel()
        }
    }
}

// A rapid project switch can cancel a read before the URLSession delegate
// is installed. Register the completion and start atomically with cancellation.
private final class PendingRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var task: URLSessionDataTask?

    func start(session: URLSession, request: URLRequest, completion: CheckedContinuation<HTTPReply, any Error>) {
        lock.withLock {
            guard !cancelled else {
                completion.resume(throwing: CancellationError())
                return
            }
            let task = session.dataTask(with: request)
            task.delegate = ResponseCollector(completion)
            self.task = task
            task.resume()
        }
    }

    func cancel() {
        let active = lock.withLock {
            cancelled = true
            return task
        }
        active?.cancel()
    }
}

private final class ServerTrust: NSObject, URLSessionDelegate {
    let address: LANAddress?

    init(address: LANAddress?) { self.address = address }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let address else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let space = challenge.protectionSpace
        // The LAN bridge creates a one-day self-signed leaf with an IP SAN. Only
        // trust that exact leaf, for the invited IP, while it passes SSL policy.
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == address.host, space.port == address.url.port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == address.fingerprint,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, address.host as CFString)) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              validate(trust, leaf: leaf, host: address.host)
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    private func validate(_ trust: SecTrust, leaf: SecCertificate, host: String) -> Bool {
        var failure: CFError?
        if SecTrustEvaluateWithError(trust, &failure) { return true }
        // LightMao 0.2.4 issues ephemeral self-signed leaves with the IP in both
        // CN and SAN but without a serverAuth EKU. Keep pinning and date checks.
        guard let failure else { return false }
        var commonName: CFString?
        guard [Int(errSecSSLBadExtendedKeyUsage), Int(errSecInvalidExtendedKeyUsage)].contains(CFErrorGetCode(failure)),
              SecCertificateCopyNormalizedIssuerSequence(leaf) == SecCertificateCopyNormalizedSubjectSequence(leaf),
              SecCertificateCopyCommonName(leaf, &commonName) == errSecSuccess,
              commonName as String? == host else { return false }
        if #available(iOS 18, *) {
            guard let start = SecCertificateCopyNotValidBeforeDate(leaf) as Date?,
                  let end = SecCertificateCopyNotValidAfterDate(leaf) as Date?,
                  start <= Date(), end >= Date() else { return false }
        }
        return SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess &&
               SecTrustEvaluateWithError(trust, nil)
    }
}

// All callbacks and mutable state are confined to URLSession's serial delegate queue.
private final class ResponseCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let completion: CheckedContinuation<HTTPReply, any Error>
    private var body = Data()
    private var overflow = false
    private let maxBytes = 6_000_000

    init(_ completion: CheckedContinuation<HTTPReply, any Error>) {
        self.completion = completion
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // In particular, never forward a bearer token to a redirect target.
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= maxBytes - body.count else {
            overflow = true
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if overflow {
            completion.resume(throwing: LinkError.tooLarge)
        } else if let error {
            completion.resume(throwing: error)
        } else if let response = task.response as? HTTPURLResponse {
            completion.resume(returning: HTTPReply(status: response.statusCode, data: body))
        } else {
            completion.resume(throwing: LinkError.invalidResponse)
        }
    }
}
