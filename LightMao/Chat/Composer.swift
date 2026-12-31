import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    let chat: ChatStore
    let voice: (VoiceMode) -> Void
    let onSend: () -> Void
    @State private var documents = false
    @State private var photos = false
    @State private var items: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var stopRun: String?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        @Bindable var draft = chat.draft
        VStack(spacing: 7) {
            if !draft.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(draft.files) { file in
                            attachment(file)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            if importing { ProgressView("正在读取附件…").font(.footnote) }
            if let operation = chat.operation {
                HStack {
                    if operation == .uploading {
                        ProgressView(value: chat.uploadProgress)
                        Text("\(Int(chat.uploadProgress * 100))%").monospacedDigit()
                    } else { ProgressView().controlSize(.small) }
                    Text(operation.caption)
                }.font(.footnote).foregroundStyle(Color.supporting).padding(.horizontal, 22)
            } else if draft.text.utf16.count > 15_000 {
                Text("\(draft.text.trimmed.utf16.count) / 16000")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(draft.text.trimmed.utf16.count > 16_000 ? Color.red : .supporting)
            }
            HStack(alignment: .bottom, spacing: 8) {
                addButton
                HStack(alignment: .bottom, spacing: 3) {
                    TextField(chat.run == nil ? "发送消息" : "可先写下下一条任务", text: $draft.text, axis: .vertical)
                        .font(.body)
                        .lineLimit(1...5)
                        .fixedSize(horizontal: false, vertical: true)
                        .focused($focused)
                        .disabled(!chat.ready || chat.operation != nil)
                        .padding(.vertical, 12).padding(.leading, 16)
                        .frame(minHeight: 46)
                        .accessibilityIdentifier("chat.input")
                    if !type.isAccessibilitySize || (draft.isEmpty && chat.run == nil) {
                        voiceButton
                    }
                    if !draft.isEmpty || chat.run != nil || chat.operation != nil {
                        submitButton
                    }
                }
                .padding(.trailing, 3)
                .floatingSurface(RoundedRectangle(cornerRadius: 25, style: .continuous))
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 6)
        .padding(.bottom, 9)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Color(uiColor: .systemBackground).opacity(0),
                                    Color(uiColor: .systemBackground).opacity(0.96)],
                           startPoint: .top, endPoint: .center).ignoresSafeArea()
        }
        .alert("停止当前任务？", isPresented: Binding(get: { stopRun != nil }, set: { if !$0 { stopRun = nil } }),
               presenting: stopRun) { run in
            Button("停止任务", role: .destructive) { chat.stop(expectedRun: run) }
                .accessibilityIdentifier("chat.stop.confirm")
            Button("取消", role: .cancel) {}
        } message: { _ in Text("电脑上已完成的操作会保留。") }
        .fileImporter(isPresented: $documents, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                let existing = chat.draft.files
                add { try await LocalFile.documents(urls, existing: existing) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { chat.notice = "未能读取附件，请重试。" }
            }
        }
        .photosPicker(isPresented: $photos, selection: $items,
                      maxSelectionCount: max(1, FileLimits.count - draft.files.count),
                      selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current)
        .onChange(of: items) { _, next in
            guard !next.isEmpty else { return }
            items = []
            let existing = chat.draft.files.map(\.size)
            add {
                var files = [LocalFile]()
                for item in next {
                    guard let file = try await item.loadTransferable(type: LocalFile.self) else {
                        throw LinkError.message("未能读取所选照片或视频。")
                    }
                    files.append(file)
                    try FileLimits.validate(sizes: existing + files.map(\.size))
                }
                return files
            }
        }
        .onChange(of: chat.target?.key) { focused = false }
    }

    private var addButton: some View {
        Menu {
            Button("照片与视频", systemImage: "photo.on.rectangle") { choose { photos = true } }
                .accessibilityIdentifier("attach.photo")
            Button("浏览文件", systemImage: "folder") { choose { documents = true } }
                .accessibilityIdentifier("attach.documents")
            if type.isAccessibilitySize { voiceActions }
        } label: {
            Image(systemName: "plus").font(.title3.weight(.medium))
                .foregroundStyle(.primary).frame(width: 46, height: 46)
                .floatingSurface(Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加附件")
        .accessibilityIdentifier("chat.attach")
        .disabled(!chat.ready || importing || chat.operation != nil)
    }

    private func attachment(_ file: LocalFile) -> some View {
        HStack(spacing: 8) {
            AttachmentIcon(file: file)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.subheadline).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .font(.caption2).foregroundStyle(Color.supporting)
            }
            Button {
                chat.draft.files.removeAll { $0.id == file.id }
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.supporting)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("移除 \(file.name)")
            .accessibilityIdentifier("attachment.remove")
            .disabled(chat.operation != nil || importing)
        }
        .padding(.leading, 12).padding(.vertical, 3)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 15))
    }

    private var voiceButton: some View {
        Menu { voiceActions } label: {
            Image(systemName: "mic").font(.title3).foregroundStyle(Color.supporting)
                .frame(width: 44, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("语音")
        .accessibilityIdentifier("chat.voice")
        .disabled(!chat.ready || importing || chat.operation != nil)
    }

    @ViewBuilder private var voiceActions: some View {
        Button("语音输入", systemImage: "mic") { openVoice(.dictate) }.accessibilityIdentifier("voice.dictate")
        Button("语音聊天", systemImage: "waveform") { openVoice(.chat) }.accessibilityIdentifier("voice.chat")
    }

    private var submitButton: some View {
        let uploading = chat.operation == .uploading
        let stopping = chat.run != nil || uploading
        let enabled = uploading || (chat.run != nil ? chat.operation == nil && !chat.needsRefresh : chat.canSend) && !importing
        return Button {
            if uploading { chat.cancelUpload() }
            else if let run = chat.run { stopRun = run }
            else {
                focused = false
                onSend()
                chat.send()
            }
        } label: {
            Image(systemName: stopping ? "stop.fill" : "arrow.up")
                .font(.system(size: stopping ? 14 : 18, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(enabled ? Color.sendBlue : Color(uiColor: .systemGray3), in: Circle())
                .frame(width: 44, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(uploading ? "取消上传" : stopping ? "停止任务" : "发送")
        .accessibilityIdentifier(uploading ? "chat.cancelUpload" : stopping ? "chat.stop" : "chat.send")
    }

    private func choose(_ action: () -> Void) {
        guard chat.mobileMedia else { chat.notice = "请更新电脑端轻喵以使用附件和语音，仍可发送文字。"; return }
        guard chat.draft.files.count < FileLimits.count else { chat.notice = "一条消息最多添加 8 个附件。"; return }
        focused = false
        action()
    }

    private func openVoice(_ mode: VoiceMode) {
        guard chat.mobileMedia else { chat.notice = "请更新电脑端轻喵以使用语音，仍可发送文字。"; return }
        focused = false
        voice(mode)
    }

    private func add(_ work: @escaping @MainActor () async throws -> [LocalFile]) {
        guard !importing else { return }
        let destination = chat.draft
        importing = true
        Task {
            defer { importing = false }
            do {
                let files = try await work()
                guard destination === chat.draft else { return }
                try FileLimits.validate(sizes: (destination.files + files).map(\.size))
                destination.files.append(contentsOf: files)
                chat.notice = nil
            } catch {
                chat.notice = (error as? LinkError)?.userMessage ?? "未能读取附件，请重新选择。"
            }
        }
    }
}

private struct AttachmentIcon: View {
    let file: LocalFile
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2)
                    .resizable().scaledToFill().frame(width: 36, height: 36)
                    .clipShape(.rect(cornerRadius: 8))
            } else {
                Image(systemName: PreviewKind(path: file.name)?.symbol ?? "doc")
                    .foregroundStyle(.tint)
            }
        }
        .accessibilityHidden(true)
        .task(id: file.id) {
            guard file.mime.hasPrefix("image/") else { return }
            let image = await Self.downsample(file.url)
            if !Task.isCancelled { thumbnail = image }
        }
    }

    nonisolated private static func downsample(_ url: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 108,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}
