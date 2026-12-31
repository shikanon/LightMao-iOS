import AVKit
import QuickLook
import SwiftUI

struct PreviewView: View {
    let item: PreviewItem
    let api: DesktopAPI
    var closeAll: (() -> Void)?
    @State private var local: LocalFile?
    @State private var document: String?
    @State private var progress = 0.0
    @State private var error: String?
    @State private var attempt = 0
    @State private var player: AVPlayer?
    @State private var duration = 0.0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label("无法预览", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text(error)
                } actions: {
                    Button("重新读取") { attempt += 1 }
                }
            } else if let document {
                if item.kind == .markdown, document.utf8.count <= MarkdownDocument.formattedBytes {
                    ScrollView {
                        RichText(text: document).frame(maxWidth: 760).padding()
                    }
                } else {
                    PlainTextPreview(text: document)
                }
            } else if let player {
                if item.kind == .audio {
                    AudioPreview(player: player, name: item.name, duration: duration)
                } else {
                    VideoPlayer(player: player)
                        .accessibilityIdentifier("preview.player")
                        .onChange(of: phase) { _, value in if value != .active { player.pause() } }
                }
            } else if let local {
                QuickPreview(file: local)
                    .accessibilityIdentifier("preview.quicklook")
            } else {
                VStack(spacing: 16) {
                    ProgressView(value: progress)
                    Text("正在从电脑读取 \(Int(progress * 100))%").font(.subheadline).foregroundStyle(Color.supporting)
                }.frame(maxWidth: 240)
            }
        }
        .navigationTitle(item.kind == .audio ? "音频预览" : item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { CloseSheet(action: closeAll) } }
        .task(id: attempt) {
            progress = 0
            error = nil
            do {
                let file = try await api.preview(item) { value in progress = value }
                try Task.checkCancellation()
                switch item.kind {
                case .markdown, .text:
                    let text = try await Self.readText(file)
                    try Task.checkCancellation()
                    document = text
                case .audio, .video:
                    let asset = AVURLAsset(url: file.url)
                    guard try await asset.load(.isPlayable) else {
                        throw LinkError.message("当前设备不支持此音视频编码，请在电脑上打开。")
                    }
                    if item.kind == .audio {
                        let length = try await asset.load(.duration).seconds
                        guard length.isFinite, length > 0, length <= Double(Int32.max) else {
                            throw LinkError.message("无法读取音频时长，请在电脑上打开。")
                        }
                        duration = length
                    }
                    try Task.checkCancellation()
                    player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    local = file
                case .pdf, .image:
                    guard QLPreviewController.canPreview(file.url as NSURL) else {
                        throw LinkError.message("此文件无法在当前设备上预览。")
                    }
                    local = file
                }
            } catch {
                if !Task.isCancelled { self.error = (error as? LinkError)?.userMessage ?? "请在电脑上打开此文件。" }
            }
        }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            local = nil
            document = nil
        }
    }

    nonisolated private static func readText(_ file: LocalFile) async throws -> String {
        let data = try Data(contentsOf: file.url)
        guard let value = String(data: data, encoding: .utf8) else {
            throw LinkError.message("请在电脑上打开非 UTF-8 文本。")
        }
        return value.hasPrefix("\u{FEFF}") ? String(value.dropFirst()) : value
    }
}

/// Let TextKit lay out a long file as it scrolls, instead of sizing its entire
/// contents inside a SwiftUI Text. Links and automatic data detection stay off.
private struct PlainTextPreview: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.accessibilityIdentifier = "preview.text"
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.dataDetectorTypes = []
        view.textContainerInset = UIEdgeInsets(top: 16, left: 13, bottom: 20, right: 13)
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.text = text
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {}
}

private struct QuickPreview: UIViewControllerRepresentable {
    let file: LocalFile
    func makeCoordinator() -> Coordinator { Coordinator(file: file) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let viewer = QLPreviewController()
        viewer.dataSource = context.coordinator
        viewer.delegate = context.coordinator
        return viewer
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
        let file: LocalFile
        init(file: LocalFile) { self.file = file }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            file.url as NSURL
        }
        nonisolated func previewController(_ controller: QLPreviewController, shouldOpen url: URL, for item: any QLPreviewItem) -> Bool {
            false
        }
    }
}

struct ReplyFileList: View {
    @Environment(\.dismiss) private var dismiss
    let files: [PreviewItem]
    let api: DesktopAPI

    var body: some View {
        NavigationStack {
            List(files) { file in
                NavigationLink(value: file) {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name).lineLimit(2)
                            if file.name != file.path {
                                Text(file.path).lineLimit(2).font(.caption).foregroundStyle(Color.supporting)
                            }
                        }
                    } icon: { Image(systemName: file.kind.symbol) }
                }
                .accessibilityIdentifier("file." + file.name)
            }
            .navigationTitle("会话文件")
            .navigationDestination(for: PreviewItem.self) { PreviewView(item: $0, api: api, closeAll: { dismiss() }) }
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
        }
    }
}
