import Foundation
import Observation

enum VoiceMode: String, Identifiable, Sendable {
    case chat, dictate
    var id: String { rawValue }
    var title: String { self == .chat ? "语音聊天" : "语音输入" }
}

struct VoiceEvent: Decodable, Sendable {
    let type: String
    let text, data: String?
    let final: Bool?
}

struct VoiceFrame: Decodable, Sendable {
    let ready: Bool
    let events: [VoiceEvent]
}

extension DesktopAPI {
    func startCall(_ mode: VoiceMode) async throws -> String {
        struct CallID: Decodable { let id: String }
        let reply: CallID = try await call(.voice, ["op": "start", "mode": mode.rawValue])
        guard !reply.id.isEmpty else { throw LinkError.invalidResponse }
        return reply.id
    }

    func frame(id: String, data: Data, muted: Bool, cancel: Bool) async throws -> VoiceFrame {
        guard data.count <= 32_000 && data.count.isMultiple(of: 2) else { throw LinkError.invalidResponse }
        return try await call(.voice, ["op": "frame", "id": id, "data": muted ? "" : data.base64EncodedString(),
                                      "muted": muted ? "1" : "0", "cancel": cancel ? "1" : "0"])
    }

    func endCall(id: String) async {
        _ = try? await transport.request(.voice, fields: ["op": "end", "id": id])
    }
}

@MainActor @Observable
final class VoiceCall {
    let mode: VoiceMode
    private let api: DesktopAPI
    private let audio: any VoiceIO
    private var closed = false
    private var shouldInterrupt = false
    private var callID: String?
    private(set) var status = "正在连接…"
    private(set) var heard = ""
    private(set) var reply = ""
    private(set) var muted = false
    private(set) var ready = false
    private(set) var error: String?
    private(set) var denied = false

    init(mode: VoiceMode, api: DesktopAPI, audio: any VoiceIO = VoiceAudio()) {
        self.api = api
        self.mode = mode
        self.audio = audio
    }

    func toggleMute() {
        guard ready, !closed else { return }
        muted.toggle()
        audio.mute(muted)
        status = muted ? "麦克风已静音" : "正在听"
    }

    func interrupt() {
        guard ready, !closed else { return }
        shouldInterrupt = true
        audio.flush()
        reply = ""
    }

    func run(onDictation: (String) -> Void) async {
        guard !closed, callID == nil else { return }
        defer { stop() }
        guard await audio.permission() else {
            denied = true
            error = "请在系统设置中允许轻喵使用麦克风。"
            return
        }
        do {
            guard !closed, !Task.isCancelled else { return }
            let id = try await api.startCall(mode)
            guard !closed, !Task.isCancelled else { await api.endCall(id: id); return }
            callID = id
            let deadline = ContinuousClock.now.advanced(by: .seconds(25))
            while !closed && !Task.isCancelled {
                let next = ContinuousClock.now.advanced(by: .milliseconds(100))
                let bytes = ready && !muted ? try audio.capture() : Data()
                let cancel = shouldInterrupt
                shouldInterrupt = false
                let frame = try await api.frame(id: id, data: bytes, muted: muted, cancel: cancel)
                guard !closed, !Task.isCancelled else { return }
                if !ready && frame.ready {
                    try audio.start(playback: mode == .chat)
                    status = "正在听"
                    ready = true
                } else if !ready && .now > deadline {
                    throw LinkError.message("语音服务连接超时，请重试。")
                }
                for event in frame.events {
                    let text = event.text ?? ""
                    switch event.type {
                    case "user":
                        heard = text
                        if mode == .dictate && event.final == true && !text.trimmed.isEmpty {
                            onDictation(text.trimmed)
                            return
                        }
                    case "assistant":
                        if !cancel && !shouldInterrupt { reply = text }
                    case "audio" where mode == .chat && !cancel && !shouldInterrupt:
                        guard let base64 = event.data, let packet = Data(base64Encoded: base64) else {
                            throw LinkError.invalidResponse
                        }
                        try audio.play(packet)
                    case "status": if !muted { status = text }
                    case "interrupt": audio.flush()
                    case "error": throw LinkError.message(text)
                    default: break
                    }
                }
                try await Task.sleep(until: next, clock: .continuous)
            }
        } catch {
            if !closed, !Task.isCancelled { self.error = error.userMessage }
        }
    }

    /// Release hardware now, even if a network frame has not returned.
    func stop() {
        guard !closed else { return }
        closed = true
        ready = false
        audio.stop()
        if let id = callID {
            callID = nil
            Task { [api] in await api.endCall(id: id) }
        }
    }
}
