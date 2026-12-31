import AVFAudio
import XCTest
@testable import LightMao

@MainActor
final class VoiceTests: XCTestCase {
    func testConverts48kHzToSigned16kHzMonoWithoutOpeningMic() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let frames = try MicrophoneFrames(input: format)
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        input.frameLength = input.frameCapacity
        let buffer = try XCTUnwrap(input.floatChannelData?[0])
        for n in 0..<4800 { buffer[n] = n % 128 < 64 ? -0.25 : 0.25 }
        frames.receive(input)
        let data = try frames.pop()
        // AVAudioConverter primes its resampler on the first buffer.
        XCTAssertGreaterThan(data.count, 0)
        XCTAssertLessThanOrEqual(data.count, 3200)
        XCTAssertTrue(data.count.isMultiple(of: 2))
        XCTAssertTrue(data.contains(where: { $0 != 0 }))
        var steady = 0
        for _ in 0..<100 {
            frames.receive(input)
            steady += try frames.pop().count
        }
        XCTAssertEqual(steady, 10 * 16_000 * 2, accuracy: 4)
        frames.mute(true)
        frames.receive(input)
        XCTAssertTrue(try frames.pop().isEmpty)
        frames.mute(false)
        for _ in 0..<30 { frames.receive(input) }
        XCTAssertEqual(try frames.pop().count, 32_000)
        XCTAssertEqual(try frames.pop().count, 32_000)
        XCTAssertTrue(try frames.pop().isEmpty)
    }

    func testDesktopVoiceChatAndDictationWithoutSendingTask() async throws {
        let invite = try await TestInvitation.fetch("lan")
        let desktop = try await Desktop.pair(code: invite.code, store: KeychainStore(service: UUID().uuidString))
        let audio = SyntheticAudio()
        let dictation = VoiceCall(mode: .dictate, api: desktop.api, audio: audio)
        var text = ""
        await dictation.run { text += $0 }
        XCTAssertEqual(text, "请整理本周的笔记")
        XCTAssertFalse(audio.playback)
        XCTAssertTrue(audio.stopped)
        let call = VoiceCall(mode: .chat, api: desktop.api, audio: audio)
        let loop = Task { await call.run { _ in XCTFail("Voice chat wrote into the composer") } }
        defer { loop.cancel(); call.stop() }
        let deadline = Date().addingTimeInterval(5)
        while audio.played == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(audio.playback)
        XCTAssertEqual(call.heard, "请整理本周的笔记")
        XCTAssertFalse(call.reply.isEmpty)
        XCTAssertGreaterThan(audio.played, 0)
        call.toggleMute()
        XCTAssertTrue(audio.muted)
        call.interrupt()
        XCTAssertGreaterThan(audio.flushes, 0)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(call.reply.isEmpty)
        call.stop()
        XCTAssertTrue(audio.stopped)
        await loop.value
        let view = try await desktop.api.view(session: "t1")
        XCTAssertEqual(view?.messages.count, 2)
        try await desktop.api.disconnect()
    }

    func testPermissionDenialDoesNotStartCall() async {
        let audio = SyntheticAudio()
        audio.authorized = false
        let call = VoiceCall(mode: .dictate, api: DesktopAPI(transport: NoCommands()), audio: audio)
        await call.run { _ in XCTFail("Unexpected text") }
        XCTAssertTrue(call.denied)
        XCTAssertTrue(audio.stopped)
    }
}

private struct NoCommands: CommandTransport {
    func request(_ action: Action, fields: [String: String]) async throws -> Data {
        XCTFail("Unexpected command")
        throw LinkError.invalidResponse
    }
}

@MainActor private final class SyntheticAudio: VoiceIO {
    var authorized = true
    var playback = false
    var muted = false
    var stopped = false
    var played = 0
    var flushes = 0

    func permission() async -> Bool { authorized }
    func start(playback: Bool) throws { self.playback = playback; stopped = false }
    func capture() throws -> Data { Data(repeating: 0, count: 3200) }
    func play(_ data: Data) throws { played += data.count }
    func mute(_ value: Bool) { muted = value }
    func flush() { flushes += 1 }
    func stop() { stopped = true }
}
