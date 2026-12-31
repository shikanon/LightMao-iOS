import Foundation

enum PreviewKind: Equatable, Sendable {
    case markdown, text, image, pdf, video, audio

    init?(path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "md", "markdown": self = .markdown
        case "txt", "log", "csv", "tsv", "json", "yaml", "yml": self = .text
        case "png", "jpg", "jpeg", "webp", "gif": self = .image
        case "pdf": self = .pdf
        case "mp3", "m4a", "wav", "aac", "ogg": self = .audio
        case "mp4", "mov", "webm", "qt": self = .video
        default: return nil
        }
    }

    var symbol: String {
        switch self {
        case .markdown, .text: "doc.text"
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .audio: "waveform"
        case .video: "film"
        }
    }
}

struct PreviewItem: Hashable, Identifiable, Sendable {
    let session, message, path: String
    let kind: PreviewKind
    var id: Self { self }
    var name: String { (path as NSString).lastPathComponent }

    init?(session: String, message: Message, path: String) {
        guard let id = message.id, message.manifest.contains(path),
              let kind = PreviewKind(path: path) else { return nil }
        self.session = session
        self.message = id
        self.path = path
        self.kind = kind
    }

    /// Links can only resolve to a file explicitly advertised in the same reply.
    static func resolve(_ target: String, in paths: [String]) -> String? {
        var name = (target.removingPercentEncoding ?? target).replacingOccurrences(of: "\\", with: "/")
        guard !name.hasPrefix("//"), name.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) == nil else { return nil }
        if name.hasPrefix("./") { name.removeFirst(2) }
        guard !name.isEmpty, !name.split(separator: "/").contains("..") else { return nil }
        if paths.contains(name) { return name }
        let candidates = paths.filter { name.hasSuffix("/" + $0) || $0.hasSuffix("/" + name) }
        return candidates.count == 1 ? candidates.first : nil
    }
}

extension DesktopAPI {
    typealias Progress = @MainActor @Sendable (Double) -> Void

    func upload(session: String, files: [LocalFile], progress: Progress) async throws -> String {
        struct Ack: Decodable { let token: String; let offset: Int }
        try FileLimits.validate(sizes: files.map(\.size))
        guard !files.isEmpty else { throw LinkError.message("请先添加附件。") }
        var token = ""
        let total = files.reduce(0) { $0 + $1.size }
        var transferred = 0
        for (index, file) in files.enumerated() {
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            var offset = 0
            while offset < file.size {
                try Task.checkCancellation()
                let count = min(file.size - offset, FileLimits.chunk)
                guard let chunk = try handle.read(upToCount: count), chunk.count == count else {
                    throw LinkError.message("附件读取不完整，请重新选择。")
                }
                let encoded = chunk.base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                let ack: Ack = try await call(.upload, [
                    "session": session, "token": token, "index": String(index), "offset": String(offset),
                    "name": file.name, "mime": file.mime, "last": offset + count == file.size ? "1" : "0",
                    "data": encoded
                ])
                try Task.checkCancellation()
                guard ack.offset == offset + count, !ack.token.isEmpty, token.isEmpty || ack.token == token else {
                    throw LinkError.message("电脑未正确接收附件，请重试。")
                }
                token = ack.token
                offset += count
                transferred += count
                await progress(Double(transferred) / Double(total))
            }
        }
        return token
    }

    func preview(_ item: PreviewItem, progress: Progress) async throws -> LocalFile {
        struct Chunk: Decodable { let token, data: String; let offset, size: Int }
        var offset = 0
        var token = ""
        var output: FileHandle?
        var local: LocalFile?
        defer { try? output?.close() }
        repeat {
            try Task.checkCancellation()
            let next: Chunk = try await call(.preview, [
                "session": item.session, "message": item.message, "path": item.path,
                "offset": String(offset), "token": token
            ])
            try Task.checkCancellation()
            guard (1...FileLimits.bytes).contains(next.size) else { throw LinkError.tooLarge }
            if (item.kind == .markdown || item.kind == .text) && next.size > FileLimits.textBytes {
                throw LinkError.message("文本预览上限为 2 MiB，请在电脑上打开。")
            }
            if offset == 0 {
                let target = try LocalFile(name: item.name, size: next.size)
                output = try FileHandle(forWritingTo: target.url)
                local = target
                token = next.token
            }
            guard let output, !token.isEmpty, next.token == token, next.offset == offset, next.size == local?.size,
                  let data = Data(base64Encoded: next.data),
                  data.count == min(next.size - offset, FileLimits.previewChunk) else {
                throw LinkError.message("预览数据不完整，请重新打开。")
            }
            try output.write(contentsOf: data)
            offset += data.count
            await progress(Double(offset) / Double(next.size))
            if offset == next.size, let local { return local }
        } while true
    }
}
