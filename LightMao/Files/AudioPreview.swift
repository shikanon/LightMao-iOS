import AVKit
import SwiftUI

struct AudioPreview: View {
    let player: AVPlayer
    let name: String
    let duration: Double
    @State private var position = 0.0
    @State private var playing = false
    @State private var dragging = false
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if height != .compact {
                    Image(systemName: "waveform")
                        .font(.system(size: 70, weight: .medium))
                        .foregroundStyle(.tint)
                        .frame(width: 164, height: 164)
                        .background(.tint.opacity(0.09), in: .rect(cornerRadius: 36))
                        .symbolEffect(.variableColor.iterative, isActive: playing && !reduceMotion)
                        .accessibilityHidden(true)
                }
                Text(name).font(.title2.bold()).multilineTextAlignment(.center)
                VStack(spacing: 0) {
                    Slider(value: $position, in: 0...duration) { editing in
                        dragging = editing
                        if !editing { seek(position) }
                    }
                    .accessibilityLabel("播放位置")
                    .accessibilityValue(clock(position) + "，总长 " + clock(duration))
                    .accessibilityIdentifier("audio.position")
                    HStack {
                        Text(clock(position)).accessibilityIdentifier("audio.elapsed")
                        Spacer()
                        Text(clock(duration))
                    }
                    .monospacedDigit().font(.caption).foregroundStyle(Color.supporting)
                }
                HStack(spacing: 30) {
                    Button { seek(position - 15) } label: {
                        Image(systemName: "gobackward.15").frame(width: 48, height: 48).contentShape(Rectangle())
                    }
                    .disabled(position == 0).accessibilityLabel("后退 15 秒")
                    Button {
                        playing ? pause() : play()
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .background(Color.sendBlue, in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(playing ? "暂停" : "播放")
                    .accessibilityIdentifier("audio.play")
                    Button { seek(position + 15) } label: {
                        Image(systemName: "goforward.15").frame(width: 48, height: 48).contentShape(Rectangle())
                    }
                    .disabled(position >= duration).accessibilityLabel("前进 15 秒")
                }
                .buttonStyle(.plain).labelStyle(.iconOnly).font(.title)
                if let issue { Text(issue).font(.footnote).foregroundStyle(Color.supporting) }
            }
            .frame(maxWidth: 450).padding(.horizontal, 28).padding(.vertical, height == .compact ? 12 : 46)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("preview.audio")
        .onChange(of: phase) { _, phase in if phase != .active { pause() } }
        .onDisappear { pause() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               AVAudioSession.RouteChangeReason(rawValue: reason) == .oldDeviceUnavailable { pause() }
        }
        .task(id: playing) {
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, !dragging else { continue }
                let seconds = player.currentTime().seconds
                if seconds.isFinite { position = min(duration, max(0, seconds)) }
                if player.currentItem?.status == .failed {
                    issue = "此音频无法播放，请在电脑上打开。"
                    pause()
                } else if player.timeControlStatus == .paused {
                    pause()
                }
            }
        }
    }

    private func play() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            if position >= duration - 0.01 { seek(0) }
            issue = nil
            player.play()
            playing = true
        } catch {
            issue = "无法播放，请检查音频设备后重试。"
        }
    }

    private func pause() {
        guard playing else { return }
        player.pause()
        playing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func seek(_ time: Double) {
        position = min(duration, max(0, time))
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
