import AVFAudio
import SwiftUI

struct VoiceView: View {
    @State private var call: VoiceCall
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(mode: VoiceMode, api: DesktopAPI, insert: @escaping (String) -> Void) {
        _call = State(initialValue: VoiceCall(mode: mode, api: api))
        self.insert = insert
    }

    private var dictate: Bool { call.mode == .dictate }

    var body: some View {
        VStack(spacing: 20) {
            Text(call.mode.title).font(.headline).padding(.top, 24)
            ScrollView {
                VStack(spacing: 18) {
                    ZStack {
                        Circle().fill(.tint.opacity(0.08)).frame(width: 122, height: 122)
                        Circle().stroke(.tint.opacity(0.18), lineWidth: 1).frame(width: 146, height: 146)
                        AssistantAvatar(size: 86)
                    }
                    .padding(.top, 18)

                    if let error = call.error {
                        Text(error).foregroundStyle(Color.supporting)
                        if call.denied, let url = URL(string: UIApplication.openSettingsURLString) {
                            Button("打开设置") { openURL(url) }
                        }
                    } else {
                        HStack(spacing: 8) {
                            if call.ready {
                                Image(systemName: call.muted ? "mic.slash.fill" : "waveform")
                                    .symbolEffect(.variableColor.iterative, isActive: !call.muted && !reduceMotion)
                                    .foregroundStyle(.tint)
                            } else { ProgressView() }
                            Text(call.status).font(.headline)
                        }
                        if !call.heard.isEmpty { Text(call.heard).foregroundStyle(Color.supporting) }
                        if !call.reply.isEmpty { Text(call.reply).font(.title3) }
                    }
                }.frame(maxWidth: .infinity).padding(.horizontal, 22)
            }
            Text(dictate ? "识别完成后可编辑文字，再手动发送。" : "通话不会写入项目会话或执行任务。")
                .foregroundStyle(Color.supporting).font(.footnote)
            HStack(alignment: .top, spacing: 36) {
                if !dictate {
                    control(call.muted ? "取消静音" : "静音",
                            symbol: call.muted ? "mic.slash.fill" : "mic.fill", action: call.toggleMute)
                    .disabled(!call.ready)
                }
                control(dictate ? "取消" : "挂断", symbol: dictate ? "xmark" : "phone.down.fill", end: true, action: hangUp)
                if !dictate {
                    control("打断", symbol: "hand.raised.fill", action: call.interrupt).disabled(!call.ready)
                }
            }
            .padding(.bottom, 22)
        }
        .multilineTextAlignment(.center)
        .task {
            await call.run { result in
                insert(result)
                dismiss()
            }
        }
        .onChange(of: phase) { _, phase in if phase == .background { hangUp() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: raw) == .began { hangUp() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { hangUp() }
        }
        .onDisappear { call.stop() }
    }

    private func control(_ title: String, symbol: String, end: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title2)
                    .frame(width: 62, height: 62)
                    .foregroundStyle(end ? Color.white : .primary)
                    .background(end ? Color.red : Color(uiColor: .tertiarySystemFill), in: Circle())
                Text(title).font(.caption)
            }
        }.buttonStyle(.plain)
    }

    private func hangUp() {
        call.stop()
        dismiss()
    }
}
