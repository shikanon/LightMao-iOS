import SwiftUI

/// Browsing a different project is provisional. Only a conversation selection
/// or an explicit new draft changes the send target.
struct Browser: View {
    let chat: ChatStore
    let sidebar: Bool
    let onSelect: () -> Void
    @State private var path: [Project]

    init(chat: ChatStore, project: Project?, sidebar: Bool = false, onSelect: @escaping () -> Void) {
        self.chat = chat
        self.sidebar = sidebar
        self.onSelect = onSelect
        _path = State(initialValue: project.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ProjectListView(chat: chat, sidebar: sidebar)
                .navigationDestination(for: Project.self) { project in
                    SessionListView(chat: chat, project: project, sidebar: sidebar, onSelect: onSelect)
                        .toolbar {
                            if sidebar {
                                ToolbarItem(placement: .principal) {
                                    Text(project.name).font(.headline).lineLimit(1)
                                        .foregroundStyle(.primary)
                                        .accessibilityLabel(project.name + "的历史会话")
                                        .accessibilityAddTraits(.isHeader)
                                }
                            } else {
                                ToolbarItem(placement: .topBarTrailing) { CloseSheet(action: onSelect) }
                            }
                        }
                }
                .toolbar {
                    if !sidebar { ToolbarItem(placement: .topBarTrailing) { CloseSheet(action: onSelect) } }
                }
        }
        .tint(.accentColor)
        .onChange(of: chat.target?.project) { old, project in
            if sidebar, let project, old == nil, path.isEmpty { path = [project] }
        }
    }
}

private struct BrowserStyle: ViewModifier {
    let sidebar: Bool
    func body(content: Content) -> some View {
        if sidebar {
            content.listStyle(.sidebar)
                .contentMargins(.top, 6, for: .scrollContent)
        } else {
            content.listStyle(.insetGrouped)
        }
    }
}

private struct ProjectListView: View {
    let chat: ChatStore
    let sidebar: Bool
    @State private var projects = [Project]()
    @State private var search = ""
    @State private var state = ListStatus()

    var body: some View {
        let filtered = projects.filter { search.trimmed.isEmpty || $0.name.localizedStandardContains(search.trimmed) }
        List {
            ForEach(filtered) { item in
                NavigationLink(value: item) {
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(.tint)
                        Text(item.name).lineLimit(2)
                        Spacer()
                        if chat.target?.project.id == item.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("当前项目")
                        }
                    }.padding(.vertical, 5)
                }
                .accessibilityIdentifier("project." + item.id)
            }
            ListFooter(state: state, empty: filtered.isEmpty, more: false,
                       hint: search.trimmed.isEmpty ? "请先在电脑上创建项目" : "没有找到匹配的项目")
        }
        .modifier(BrowserStyle(sidebar: sidebar))
        .navigationTitle("项目")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索项目")
        .task(id: state.revision) {
            await state.load {
                let list = try await chat.api.projects()
                try Task.checkCancellation()
                projects = list.projects
            }
        }
        .refreshable { state.reload() }
    }
}

private struct SessionListView: View {
    let chat: ChatStore
    let project: Project
    let sidebar: Bool
    let onSelect: () -> Void
    @State private var sessions = [Conversation]()
    @State private var cursor = ""
    @State private var search = ""
    @State private var searching = false
    @State private var state = ListStatus()

    var body: some View {
        let filtered = sessions.filter {
            search.trimmed.isEmpty || ($0.title + "\n" + $0.summary).localizedStandardContains(search.trimmed)
        }
        List {
            Section {
                Button { open(nil) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.pencil")
                        Text("新建会话").fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.body.weight(.semibold)).padding(.vertical, 6)
                }
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("session.new")
                .disabled(!chat.canBrowse)
            }
            Section {
                ForEach(filtered) { item in
                    Button { open(item) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title.trimmed.isEmpty ? "新会话" : item.title)
                                    .font(.body.weight(.medium)).lineLimit(2)
                                if !item.summary.isEmpty {
                                    Text(item.summary)
                                        .font(.subheadline)
                                        .foregroundStyle(Color.supporting)
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                            if item.status == "running" {
                                Image(systemName: "ellipsis.circle.fill").foregroundStyle(.green).accessibilityLabel("执行中")
                            } else if item.status == "failed" {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(.red).accessibilityLabel("执行失败")
                            }
                            if item.id == chat.target?.session {
                                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("当前会话")
                            }
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(item.id == chat.target?.session ? .isSelected : [])
                    .listRowBackground(sidebar ? activeRow(item) : nil)
                    .accessibilityIdentifier("session." + item.id)
                    .disabled(!chat.canBrowse)
                }
                ListFooter(state: state, empty: filtered.isEmpty, more: !cursor.isEmpty,
                           hint: search.trimmed.isEmpty ? "这个项目还没有会话" : "已加载的会话中没有匹配结果")
            } header: {
                if !sidebar { Text("历史会话") }
            }
        }
        .modifier(BrowserStyle(sidebar: sidebar))
        .navigationTitle(project.name)
        .searchable(text: $search, isPresented: $searching,
                    placement: sidebar ? .navigationBarDrawer(displayMode: .always) : .automatic,
                    prompt: sidebar ? "搜索" : "搜索会话")
        .task(id: state.revision) {
            let from = state.append ? cursor : ""
            await state.load {
                let page = try await chat.api.sessions(project: project.id, cursor: from)
                try Task.checkCancellation()
                var seen = Set(from.isEmpty ? [] : sessions.map(\.id))
                let fresh = page.sessions.filter { seen.insert($0.id).inserted }
                sessions = from.isEmpty ? fresh : sessions + fresh
                cursor = page.cursor == from ? "" : page.cursor ?? ""
            }
        }
        .onChange(of: chat.rev) { state.reload() }
        .refreshable { state.reload() }
    }

    private func activeRow(_ item: Conversation) -> some View {
        let active = item.id == chat.target?.session
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(active ? Color.accentColor.opacity(0.12) : .clear)
            .padding(.vertical, 2)
    }

    private func open(_ item: Conversation?) {
        searching = false
        chat.select(project, session: item?.id, title: item?.title ?? "")
        onSelect()
    }
}

@MainActor @Observable private final class ListStatus {
    var loading = true
    var issue: LinkError?
    var revision = 0
    var append = false

    func reload(append: Bool = false) {
        self.append = append
        revision += 1
    }

    func load(_ work: () async throws -> Void) async {
        let ticket = revision
        var delay = 1
        loading = true
        issue = nil
        defer { if ticket == revision { loading = false } }
        while !Task.isCancelled, ticket == revision {
            do {
                try await work()
                if ticket == revision { issue = nil }
                return
            } catch {
                guard ticket == revision, !Task.isCancelled else { return }
                let error = error as? LinkError ?? .network
                issue = error
                if !error.transient { return }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 15)
            }
        }
    }
}

private struct ListFooter: View {
    let state: ListStatus
    let empty, more: Bool
    let hint: String

    var body: some View {
        if let issue = state.issue {
            Button { state.reload(append: state.append) } label: {
                Label(issue.userMessage + " 点此重试", systemImage: "arrow.clockwise")
                    .font(.subheadline)
            }
        } else if state.loading {
            ProgressView().frame(maxWidth: .infinity).accessibilityLabel("正在加载")
        } else {
            if empty {
                Text(hint).font(.callout).foregroundStyle(Color.supporting)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            if more {
                Button { state.reload(append: true) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.down").font(.footnote.bold())
                        Text("加载更多").fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("session.more")
            }
        }
    }
}
