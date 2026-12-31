import SwiftUI

struct ChatScreen: View {
    let chat: ChatStore
    let disconnect: () -> Void
    @Environment(\.horizontalSizeClass) private var width
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var sidebarRevision = 0

    var body: some View {
        if width == .regular, chat.readError?.requiresPairing != true {
            NavigationSplitView(columnVisibility: $columns) {
                Browser(chat: chat, project: chat.target?.project, sidebar: true) {}
                    .id(sidebarRevision)
                    .navigationSplitViewColumnWidth(min: 250, ideal: 296, max: 370)
            } detail: {
                ChatDetail(chat: chat, disconnect: disconnect) {
                    sidebarRevision += 1
                    withAnimation { columns = .all }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            ChatDetail(chat: chat, disconnect: disconnect, revealHistory: nil)
        }
    }
}

struct ChatDetail: View {
    let chat: ChatStore
    let disconnect: () -> Void
    let revealHistory: (() -> Void)?
    @State private var sheet: Panel?
    @State private var confirmDisconnect = false
    @State private var scrollRequest = 0

    enum Panel: Identifiable {
        case browse(Project?)
        case files([PreviewItem])
        case preview(PreviewItem)
        case voice(VoiceMode)
        var id: String {
            switch self {
            case .browse: "browse"
            case .files: "files"
            case .preview: "preview"
            case .voice: "voice"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                notices
                if chat.ready {
                    MessagesView(chat: chat, request: scrollRequest, open: show)
                        .id(chat.target?.key)
                } else {
                    placeholder.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if chat.target != nil, chat.readError?.requiresPairing != true {
                    Composer(chat: chat, voice: { show(.voice($0)) }, onSend: { scrollRequest += 1 })
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if revealHistory == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("切换项目", systemImage: "folder") { show(.browse(nil)) }
                            .tint(.primary).disabled(!chat.canBrowse || chat.readError?.requiresPairing == true)
                            .accessibilityIdentifier("chat.projects")
                    }
                }
                ToolbarItem(placement: .principal) { header }
                ToolbarItem(placement: .topBarTrailing) { computer }
            }
            .sheet(item: $sheet, onDismiss: { chat.setPaused(false) }) { sheet in
                switch sheet {
                case .browse(let project):
                    Browser(chat: chat, project: project) { self.sheet = nil }
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                case .files(let items):
                    ReplyFileList(files: items, api: chat.api)
                case .preview(let item):
                    NavigationStack { PreviewView(item: item, api: chat.api) }
                case .voice(let mode):
                    VoiceView(mode: mode, api: chat.api) { text in
                        if !chat.draft.text.isEmpty { chat.draft.text += " " }
                        chat.draft.text += text
                    }
                }
            }
            .alert("断开与「\(chat.desktop.computer)」的连接？", isPresented: $confirmDisconnect) {
                Button("断开连接", role: .destructive, action: disconnect)
                    .accessibilityIdentifier("disconnect.confirm")
                Button("取消", role: .cancel) {}
            } message: {
                Text("已提交的任务会在电脑上继续。此设备上的草稿将被清除，再次连接需要重新配对。")
            }
        }
    }

    private func show(_ panel: Panel) {
        guard chat.canBrowse, chat.readError?.requiresPairing != true else { return }
        switch panel {
        case .browse: break
        default: chat.setPaused(true)
        }
        sheet = panel
    }

    private var header: some View {
        Button {
            if let revealHistory { revealHistory() }
            else { show(.browse(chat.target?.project)) }
        } label: {
            HStack(spacing: 8) {
                AssistantAvatar(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(chat.target == nil ? "轻喵" : chat.title)
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        Image(systemName: revealHistory == nil ? "chevron.down" : "sidebar.left").font(.caption2.bold()).foregroundStyle(Color.supporting)
                    }
                    Text(chat.target?.project.name ?? chat.desktop.computer)
                        .font(.caption).foregroundStyle(Color.supporting).lineLimit(1)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
            .frame(maxWidth: 238)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("历史会话，\(chat.title)，\(chat.target?.project.name ?? "")")
        .accessibilityIdentifier("chat.history")
        .disabled(!chat.canBrowse || chat.readError?.requiresPairing == true)
    }

    private var computer: some View {
        Menu {
            Section(chat.desktop.computer + " · " + (chat.desktop.throughRelay ? "公网" : "局域网")) {
                if chat.readError?.requiresPairing != true {
                    if let project = chat.target?.project {
                        Button("新建会话", systemImage: "square.and.pencil") { chat.select(project, session: nil) }
                            .accessibilityIdentifier("chat.new")
                    }
                    Button("刷新对话", systemImage: "arrow.clockwise") { chat.refresh() }
                        .accessibilityIdentifier("chat.refresh")
                }
                Button("断开连接", systemImage: "link.badge.minus", role: .destructive) {
                    confirmDisconnect = true
                }.accessibilityIdentifier("chat.disconnect")
            }
        } label: {
            Image(systemName: "desktopcomputer")
                .foregroundStyle(.primary)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(chat.readError == nil ? .green : .orange)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
        }
        .accessibilityLabel("电脑连接与刷新，\(chat.desktop.throughRelay ? "公网" : "局域网")")
        .accessibilityIdentifier("chat.computer")
        .disabled(!chat.canBrowse)
    }

    @ViewBuilder private var notices: some View {
        if let error = chat.readError, chat.snapshot != nil, !error.requiresPairing {
            Button(action: chat.refresh) {
                Label(error.userMessage + (error.transient ? " 正在重连…" : " 点此刷新"),
                      systemImage: "arrow.clockwise")
                    .foregroundStyle(.orange).font(.footnote)
            }.padding(8)
        }
        if let notice = chat.notice {
            HStack(spacing: 10) {
                Text(notice).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                Button("关闭提示", systemImage: "xmark.circle.fill") { chat.notice = nil }
                    .labelStyle(.iconOnly).foregroundStyle(Color.supporting)
                    .frame(minWidth: 32, minHeight: 36)
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
            .background(Color.orange.opacity(0.12))
        }
        if let view = chat.snapshot, view.run != nil, chat.ready {
            Button { scrollRequest += 1 } label: {
                HStack(spacing: 6) {
                    if view.decision != nil {
                        Image(systemName: "questionmark.bubble")
                        Text("已调用 \(view.tools ?? 0) 次工具")
                    } else {
                        ProgressView().controlSize(.mini)
                        Text("执行中 · 调用工具 \(view.tools ?? 0) 次")
                    }
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.tint.opacity(0.09), in: Capsule())
            }.padding(.bottom, 3)
            if !view.supportsDecision {
                Text("此版本暂不支持同步提问，如有等待请在电脑上查看。")
                    .font(.footnote).foregroundStyle(Color.supporting).padding(.horizontal)
            }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if let error = chat.readError {
            ContentUnavailableView {
                Label(error.requiresPairing ? "需要重新配对" : "无法同步", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(error.userMessage + (error.transient ? " 将自动重试。" : ""))
            } actions: {
                if error.requiresPairing {
                    Button("断开连接", role: .destructive) { confirmDisconnect = true }
                } else {
                    Button("立即重试", action: chat.refresh)
                }
            }
        } else if chat.noProjects {
            ContentUnavailableView {
                Label("还没有项目", systemImage: "folder")
            } description: { Text("在电脑端轻喵中创建项目，然后刷新。") }
            actions: { Button("刷新", action: chat.refresh) }
        } else {
            ProgressView("正在同步…")
        }
    }
}
