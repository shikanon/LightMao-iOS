import SwiftUI

struct MessagesView: View {
    let chat: ChatStore
    let request: Int
    let open: (ChatDetail.Panel) -> Void
    @State private var following = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let view = chat.snapshot, !view.messages.isEmpty || view.run != nil || view.failure?.isEmpty == false {
            transcript(view)
        } else if chat.operation != nil || chat.needsRefresh {
            ProgressView("正在同步…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 13) {
                AssistantAvatar(size: 88)
                Text("想让我帮你做什么？").font(.title2.bold())
                if let name = chat.target?.project.name {
                    Label(name, systemImage: "folder")
                        .font(.subheadline).foregroundStyle(Color.supporting)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func transcript(_ view: Snapshot) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                // A snapshot is bounded to 50 messages. Lay it out before anchoring
                // so estimated off-screen row heights cannot leave an empty viewport.
                VStack(alignment: .leading, spacing: 18) {
                    if view.older == true {
                        Text("仅显示最近 50 条消息").font(.footnote).foregroundStyle(Color.supporting)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(Array(view.messages.enumerated()), id: \.offset) { _, message in
                        if message.fromMe { userBubble(message) }
                        else { reply(message) }
                    }
                    if let run = view.run {
                        if let progress = view.progress, !progress.isEmpty {
                            RichText(text: progress)
                        } else if view.decision == nil {
                            Label("轻喵正在处理…", systemImage: "sparkles")
                                .foregroundStyle(Color.supporting).font(.subheadline)
                        }
                        if let question = view.decision {
                            DecisionCard(decision: question, run: run, chat: chat)
                                .id(run + "/" + question.id)
                        }
                    } else if let failure = view.failure, !failure.isEmpty {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red).font(.callout).textSelection(.enabled)
                    } else if ["failed", "cancelled", "interrupted"].contains(view.status) {
                        Text(view.status == "failed" ? "执行失败" : view.status == "cancelled" ? "任务已停止" : "任务已中断")
                            .font(.footnote).foregroundStyle(Color.supporting).frame(maxWidth: .infinity)
                    }
                    Color.clear.frame(height: 1).id("latest")
                        // Track the marker rather than every scroll offset. This
                        // also keeps manual reading and jump-to-latest on iOS 17.
                        .onGeometryChange(for: Bool.self) { marker in
                            guard let viewport = marker.bounds(of: .scrollView(axis: .vertical)) else { return true }
                            return marker.size.height - viewport.maxY < 92
                        } action: { following = $0 }
                }
                .padding(.horizontal, 18).padding(.top, 18)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
            .modifier(InitialScrollAnchor())
            .scrollDismissesKeyboard(.interactively)
            .refreshable { chat.refresh() }
            .overlay(alignment: .bottom) {
                if !following {
                    Button { scroll(reader) } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            .foregroundStyle(.primary).floatingSurface(Circle())
                    }
                    .accessibilityLabel("回到最新消息")
                    .accessibilityIdentifier("chat.bottom")
                    .padding(.bottom, 10)
                }
            }
            .onChange(of: request) { scroll(reader) }
            .onChange(of: view) { previous, next in
                if following || next.decision?.id != previous.decision?.id && next.decision != nil {
                    scroll(reader)
                }
            }
        }
    }

    private func scroll(_ reader: ScrollViewProxy) {
        following = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            reader.scrollTo("latest", anchor: .bottom)
        }
    }

    private func userBubble(_ message: Message) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(verbatim: message.text)
                .textSelection(.enabled)
                .lineSpacing(3).foregroundStyle(.white)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(Color.sendBlue, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            if let count = message.attachments, count > 0 {
                Label("\(count) 个附件", systemImage: "paperclip")
                    .font(.caption).foregroundStyle(Color.supporting)
            }
        }
        .padding(.leading, 42)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func reply(_ message: Message) -> some View {
        let paths = message.manifest
        let files = paths.compactMap { PreviewItem(session: chat.target?.session ?? "", message: message, path: $0) }
        return VStack(alignment: .leading, spacing: 0) {
            if !message.text.isEmpty {
                RichText(text: message.text, files: paths) { path in
                    if let item = files.first(where: { $0.path == path }) { open(.preview(item)) }
                }
            }
            if !files.isEmpty {
                Button {
                    if files.count == 1, let file = files.first { open(.preview(file)) }
                    else { open(.files(files)) }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: files.count == 1 ? files.first?.kind.symbol ?? "doc" : "folder")
                        Text(files.count == 1 ? files.first?.name ?? "预览文件" : "预览文件 · \(files.count)")
                            .font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .padding(.horizontal, 15).frame(minHeight: 44)
                    .background(Color.accentColor.opacity(0.085), in: .capsule)
                }
                .accessibilityIdentifier("reply.files")
                .padding(.top, 12)
            }
            if !message.text.isEmpty {
                CopyButton(raw: message.text).padding(.leading, -12)
            }
        }
    }
}

private struct InitialScrollAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}
