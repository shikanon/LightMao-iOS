import AVFAudio
import Foundation

@MainActor protocol VoiceIO: AnyObject {
    func permission() async -> Bool
    func start(playback: Bool) throws
    func capture() throws -> Data
    func play(_ data: Data) throws
    func mute(_ value: Bool)
    func flush()
    func stop()
}

/// The audio callback owns the converter. A lock protects the small rolling
/// buffer shared with the network loop. No session or UI work runs in the tap.
final class MicrophoneFrames: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    private var muted = false
    private var failed = false
    private let converter: AVAudioConverter
    private let output: AVAudioFormat

    init(input: AVAudioFormat) throws {
        guard input.sampleRate > 0, input.channelCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                        channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: format) else {
            throw LinkError.message("无法转换麦克风音频，请检查输入设备。")
        }
        self.output = format
        self.converter = converter
    }

    func install(on node: AVAudioInputNode, format: AVAudioFormat) throws {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            try node.installAudioTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                self?.receive(AVAudioPCMBuffer(copying: buffer))
            }
            return
        }
        #endif
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
    }

    // The converter pulls synchronously and must only receive this input once.
    private final class Packet: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            defer { buffer = nil }
            status.pointee = buffer == nil ? .noDataNow : .haveData
            return buffer
        }
    }

    func receive(_ input: AVAudioPCMBuffer) {
        guard !lock.withLock({ muted || failed }), input.frameLength > 0 else { return }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 16_000 / input.format.sampleRate))
        guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
        let packet = Packet(input)
        var error: NSError?
        let result = converter.convert(to: pcm, error: &error) { _, status in packet.take(status) }
        guard result != .error, error == nil, let samples = pcm.int16ChannelData?[0] else {
            lock.withLock { failed = true }
            return
        }
        let block = Data(bytes: samples, count: Int(pcm.frameLength) * 2)
        lock.withLock {
            guard !muted else { return }
            bytes.append(block)
            if bytes.count > 64_000 { bytes.removeFirst(bytes.count - 64_000) }
        }
    }

    func mute(_ value: Bool) {
        lock.withLock {
            muted = value
            bytes.removeAll(keepingCapacity: true)
        }
    }

    func pop() throws -> Data {
        try lock.withLock {
            guard !failed else { throw LinkError.message("麦克风音频转换失败。") }
            let length = min(32_000, bytes.count)
            defer { bytes.removeFirst(length) }
            return Data(bytes.prefix(length))
        }
    }
}

@MainActor final class VoiceAudio: VoiceIO {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var input: MicrophoneFrames?
    private var player: AVAudioPlayerNode?
    private var queued = 0
    private var playbackID = 0
    private var hasSession = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!

    func permission() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func start(playback: Bool) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            hasSession = true
            let mic = engine.inputNode
            if playback {
                try mic.setVoiceProcessingEnabled(true)
                let speaker = AVAudioPlayerNode()
                engine.attach(speaker)
                engine.connect(speaker, to: engine.mainMixerNode, format: format)
                player = speaker
            }
            let hardware = mic.outputFormat(forBus: 0)
            let frames = try MicrophoneFrames(input: hardware)
            try frames.install(on: mic, format: hardware)
            input = frames
            engine.prepare()
            try engine.start()
            player?.play()
        } catch {
            stop()
            throw LinkError.message("无法启动语音，请检查麦克风和音频设备，或结束其他通话。")
        }
    }

    func capture() throws -> Data {
        guard let input else { return Data() }
        guard engine?.isRunning == true else { throw LinkError.message("音频设备已断开，请重新连接。") }
        return try input.pop()
    }

    func play(_ data: Data) throws {
        guard let player, !data.isEmpty else { return }
        guard data.count.isMultiple(of: 2), data.count + queued <= 4 * 1024 * 1024,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 2)),
              let samples = pcm.floatChannelData?[0] else {
            throw LinkError.message("语音数据异常或播放延迟过高，请重新连接。")
        }
        pcm.frameLength = pcm.frameCapacity
        data.withUnsafeBytes { raw in
            for i in 0..<Int(pcm.frameLength) {
                let sample = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)
                samples[i] = Float(Int16(littleEndian: sample)) / 32768
            }
        }
        let id = playbackID
        let size = data.count
        queued += size
        player.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackID == id else { return }
                self.queued -= size
            }
        }
    }

    func mute(_ value: Bool) {
        input?.mute(value)
        if let node = engine?.inputNode, node.isVoiceProcessingEnabled {
            node.isVoiceProcessingInputMuted = value
        }
    }

    func flush() {
        playbackID += 1
        queued = 0
        player?.stop()
        if engine?.isRunning == true { player?.play() }
    }

    func stop() {
        playbackID += 1
        queued = 0
        input?.mute(true)
        if input != nil { engine?.inputNode.removeTap(onBus: 0) }
        input = nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        if hasSession { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        hasSession = false
    }
}
