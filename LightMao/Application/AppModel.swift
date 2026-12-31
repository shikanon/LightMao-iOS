import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    private let store: any PairStore
    private(set) var chat: ChatStore?
    private(set) var pairing = false
    private var started = false
    var error: String?

    init(store: any PairStore = KeychainStore()) {
        self.store = store
    }

    func restore() {
        guard !started else { return }
        started = true
        LocalFile.purgePreviousLaunch()
        do {
            if let record = try store.load() {
                attach(try Desktop.restore(pair: record))
            }
        } catch {
            self.error = error.userMessage
        }
    }

    func pair(_ code: String) async {
        guard chat == nil, !pairing else { return }
        pairing = true
        error = nil
        defer { pairing = false }
        do {
            let desktop = try await Desktop.pair(code: code, store: store)
            attach(desktop)
        } catch {
            if let issue = error as? LinkError, issue == .network, code.trimmed.hasPrefix("LM1|") {
                self.error = "无法连接。请确认两台设备在同一网络，并在系统设置中允许轻喵访问本地网络。"
            } else {
                self.error = error.userMessage
            }
        }
    }

    private func attach(_ desktop: Desktop) {
        let session = ChatStore(desktop: desktop, store: store)
        chat = session
        session.start()
    }

    func disconnect() {
        guard let current = chat, current.operation == nil else { return }
        current.close()
        chat = nil
        error = nil
        do { try store.clear() } catch { self.error = error.userMessage }
        Task { [weak self] in
            do { try await current.api.disconnect() } catch {
                guard let self, self.chat == nil, !self.pairing, self.error == nil else { return }
                self.error = "本机已断开。若要立即撤销电脑端授权，请在电脑上点「关闭连接」。"
            }
        }
    }
}
