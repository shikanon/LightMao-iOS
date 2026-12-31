import Foundation
import Observation

struct ChatTarget: Hashable, Sendable {
    let project: Project
    let session: String?

    var key: Key { Key(project: project.id, session: session) }

    struct Key: Hashable {
        let project: String
        let session: String?
    }
}

@MainActor @Observable
final class Draft {
    var text = ""
    var files: [LocalFile] = []
    var isEmpty: Bool { text.trimmed.isEmpty && files.isEmpty }
}

@MainActor @Observable
final class ChatStore {
    enum Operation: Equatable {
        case creating, uploading, sending, stopping, answering

        var caption: String {
            switch self {
            case .creating: "正在新建会话"
            case .uploading: "正在上传附件"
            case .sending: "正在发送"
            case .stopping: "正在停止任务"
            case .answering: "正在提交回答"
            }
        }
    }

    private(set) var desktop: Desktop
    private let store: any PairStore
    private(set) var target: ChatTarget?
    private(set) var snapshot: Snapshot?
    private(set) var draft = Draft()
    private(set) var operation: Operation?
    private(set) var uploadProgress = 0.0
    private(set) var mobileMedia = false
    private(set) var noProjects = false
    private(set) var readError: LinkError?
    private(set) var isSyncing = false
    private(set) var needsRefresh = false
    private(set) var rev = 0
    private var titleHint = ""
    private var drafts = [ChatTarget.Key: Draft]()
    private var active = true
    private var paused = false
    private var closed = false
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var epoch = 0
    var notice: String?

    var api: DesktopAPI { desktop.api }
    var title: String {
        let text = snapshot?.title.trimmed ?? titleHint
        return text.isEmpty ? "新会话" : text
    }
    var run: String? { snapshot?.run }
    var ready: Bool {
        target != nil && (target?.session == nil || snapshot != nil) && readError?.requiresPairing != true
    }
    var canSend: Bool {
        ready && !needsRefresh && run == nil && operation == nil &&
        !draft.isEmpty && draft.text.trimmed.utf16.count <= 16_000
    }
    var canBrowse: Bool { !closed && operation == nil }

    init(desktop: Desktop, store: any PairStore) {
        self.desktop = desktop
        self.store = store
    }

    func start() { scheduleRead() }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        scheduleRead()
    }

    func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        scheduleRead()
    }

    func refresh() {
        guard operation == nil else { return }
        scheduleRead(force: true)
    }

    func close() {
        closed = true
        cancelRead()
        writer?.cancel()
        drafts.removeAll()
        draft = Draft()
        snapshot = nil
        target = nil
    }

    func select(_ project: Project, session: String?, title: String = "") {
        guard canBrowse, readError?.requiresPairing != true else { return }
        let next = ChatTarget(project: project, session: session)
        if target?.key == next.key { refresh(); return }
        if let target, !draft.isEmpty { drafts[target.key] = draft }
        draft = drafts.removeValue(forKey: next.key) ?? Draft()
        target = next
        titleHint = title
        snapshot = nil
        notice = nil
        readError = nil
        needsRefresh = false
        noProjects = false
        scheduleRead(force: true)
    }

    private func cancelRead() {
        epoch &+= 1
        reader?.cancel()
        reader = nil
        isSyncing = false
    }

    private func scheduleRead(force: Bool = false) {
        cancelRead()
        guard active, !paused, !closed, operation == nil, readError?.requiresPairing != true else { return }
        let ticket = epoch
        reader = Task { [weak self] in
            var delay = 1
            var unconditional = force
            while !Task.isCancelled {
                do {
                    guard let interval = try await self?.readOnce(ticket: ticket, force: unconditional) else { return }
                    delay = 1
                    unconditional = false
                    try await Task.sleep(for: .milliseconds(interval))
                } catch {
                    guard !Task.isCancelled, self?.epoch == ticket else { return }
                    let problem = error as? LinkError ?? .network
                    self?.readError = problem
                    guard problem.transient else { return }
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 15)
                }
            }
        }
    }

    private func ensureCurrent(_ ticket: Int) throws {
        guard ticket == epoch, !Task.isCancelled, !closed else { throw CancellationError() }
    }

    private func readOnce(ticket: Int, force: Bool) async throws -> Int? {
        try ensureCurrent(ticket)
        isSyncing = true
        defer { if ticket == epoch { isSyncing = false } }
        if target == nil {
            let list = try await api.projects()
            try ensureCurrent(ticket)
            mobileMedia = list.mobileMedia ?? false
            let saved = desktop.saved?.position
            guard let project = list.projects.first(where: { $0.id == saved?.project }) ?? list.projects.first else {
                readError = nil
                noProjects = true
                return 8000
            }
            noProjects = false
            if let saved, project.id == saved.project {
                do {
                    let view = try await api.view(session: saved.session)
                    try ensureCurrent(ticket)
                    target = ChatTarget(project: project, session: saved.session)
                    apply(view)
                    return run == nil ? 8000 : 1800
                } catch LinkError.message {
                    // A deleted or archived conversation should not block the next launch.
                    try ensureCurrent(ticket)
                }
            }
            let page = try await api.sessions(project: project.id)
            try ensureCurrent(ticket)
            titleHint = page.sessions.first?.title ?? ""
            target = ChatTarget(project: project, session: page.sessions.first?.id)
        }
        guard let session = target?.session else {
            readError = nil
            return nil
        }
        let version = force || needsRefresh ? "" : snapshot?.version ?? ""
        let view = try await api.view(session: session, version: version)
        try ensureCurrent(ticket)
        apply(view)
        return run == nil ? 8000 : 1800
    }

    private func apply(_ next: Snapshot?) {
        readError = nil
        needsRefresh = false
        if let next {
            mobileMedia = next.mobileMedia ?? mobileMedia
            if snapshot != next { snapshot = next }
        }
        if let target, let session = target.session { remember(project: target.project.id, session: session) }
    }

    private func remember(project: String, session: String) {
        let position = Position(project: project, session: session)
        guard var saved = desktop.saved, saved.position != position else { return }
        saved.position = position
        do {
            try store.save(saved)
            desktop.saved = saved
        } catch {
            notice = "未能保存上次查看的位置，当前对话仍可继续。"
        }
    }

    func send() {
        guard canSend, let target else { return }
        let files = draft.files
        guard files.isEmpty || mobileMedia else { notice = "请更新电脑端轻喵后再使用附件。"; return }
        let text = draft.text.trimmed
        let prompt = text.isEmpty ? "请查看附件。" : text
        write(target.session == nil ? .creating : .sending) { [self] in
            let session: String
            if let existing = target.session {
                session = existing
            } else {
                session = try await api.create(project: target.project.id)
                try Task.checkCancellation()
                // Move this draft to the confirmed session, even if upload later fails.
                self.target = ChatTarget(project: target.project, session: session)
                remember(project: target.project.id, session: session)
                rev &+= 1
            }
            var token: String?
            if !files.isEmpty {
                uploadProgress = 0
                operation = .uploading
                token = try await api.upload(session: session, files: files) { [weak self] progress in
                    self?.uploadProgress = progress
                }
                try Task.checkCancellation()
            }
            operation = .sending
            _ = try await api.send(session: session, prompt: prompt, upload: token)
            draft = Draft()
        }
    }

    func cancelUpload() {
        guard operation == .uploading else { return }
        writer?.cancel()
    }

    func stop(expectedRun: String) {
        guard ready, run == expectedRun, !needsRefresh else { return }
        write(.stopping) { [self] in try await api.stop(run: expectedRun) }
    }

    func answer(_ answer: Decision.Answer, to decision: Decision, run expectedRun: String) {
        guard ready, let session = target?.session, expectedRun == run, decision == snapshot?.decision, !needsRefresh else { return }
        write(.answering) { [self] in
            try await api.answer(session: session, run: expectedRun, decision: decision, answer: answer)
        }
    }

    // Only reads are ever retried. Even if a request was lost after the desktop
    // committed it, a second send/stop/answer requires an explicit user action.
    private func write(_ initial: Operation, job: @escaping @MainActor () async throws -> Void) {
        guard operation == nil, !closed else { return }
        cancelRead()
        operation = initial
        notice = nil
        writer = Task { [weak self] in
            guard let self else { return }
            do {
                try await job()
                needsRefresh = true
                rev &+= 1
            } catch {
                let issue = error as? LinkError ?? .network
                if issue.requiresPairing {
                    readError = issue
                } else if operation == .uploading {
                    notice = Task.isCancelled ? "已取消上传，附件保留在草稿中。" : "消息未发送。\(issue.userMessage)"
                } else if issue.transient || issue == .invalidResponse || issue == .invalidEnvelope {
                    if operation == .creating {
                        notice = "未收到新建确认，请先在历史会话中核对，避免重复新建。"
                        rev &+= 1
                    } else {
                        needsRefresh = true
                        notice = "未收到操作确认，已请求刷新。请先核对结果，避免重复提交。"
                    }
                } else {
                    notice = issue.userMessage
                }
            }
            operation = nil
            writer = nil
            scheduleRead(force: true)
        }
    }
}
