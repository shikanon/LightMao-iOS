import CoreTransferable
import Foundation
import UniformTypeIdentifiers

enum FileLimits {
    static let count = 8
    static let bytes = 64 * 1024 * 1024
    static let textBytes = 2 * 1024 * 1024
    static let chunk = 65_536
    static let previewChunk = 1536 * 1024

    static func validate(sizes: [Int]) throws {
        guard sizes.count <= count else { throw LinkError.message("一条消息最多添加 8 个附件。") }
        var remaining = bytes
        for size in sizes {
            guard size > 0 else { throw LinkError.message("不能添加空文件。") }
            guard size <= remaining else { throw LinkError.message("附件合计不能超过 64 MiB。") }
            remaining -= size
        }
    }

    static func name(_ original: String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\"))
        var name = original.components(separatedBy: forbidden).joined(separator: "_").trimmed
        if name.isEmpty || name == "." || name == ".." { return "附件" }
        if name.utf16.count > 180 {
            let ext = (name as NSString).pathExtension
            let suffix = ext.isEmpty || ext.utf16.count > 16 ? "" : "." + ext
            name = String(name.prefix(180 - suffix.utf16.count))
            while name.utf16.count + suffix.utf16.count > 180 { name.removeLast() }
            name += suffix
        }
        return name
    }
}

/// An original-byte snapshot, held only for the lifetime of a draft or preview.
/// The display name is never used to construct a path.
final class LocalFile: Identifiable, Sendable {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LightMaoTransfer", isDirectory: true)

    let id = UUID()
    let url: URL
    let name: String
    let size: Int
    let mime: String

    static func purgePreviousLaunch() {
        try? FileManager.default.removeItem(at: directory)
    }

    init(name: String, size: Int) throws {
        self.name = FileLimits.name(name)
        self.size = size
        let ext = (self.name as NSString).pathExtension
        let type = UTType(filenameExtension: ext)
        mime = type?.preferredMIMEType ?? "application/octet-stream"
        let file = Self.directory.appendingPathComponent(id.uuidString)
        url = ext.range(of: "^[a-zA-Z0-9]{1,16}$", options: .regularExpression) == nil
            ? file : file.appendingPathExtension(ext)
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try Data().write(to: url, options: [.completeFileProtection, .withoutOverwriting])
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    private static func copy(_ source: URL, remaining: Int) throws -> LocalFile {
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize else { throw LinkError.message("请选择可读取的文件。") }
        try FileLimits.validate(sizes: [size])
        guard size <= remaining else { throw LinkError.message("附件合计不能超过 64 MiB。") }
        let local = try LocalFile(name: source.lastPathComponent, size: size)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: local.url)
        defer { try? output.close() }
        var copied = 0
        while let data = try input.read(upToCount: 256 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            copied += data.count
            guard copied <= size else { throw LinkError.message("文件已变化，请重新选择。") }
            try output.write(contentsOf: data)
        }
        guard copied == size else { throw LinkError.message("文件未下载完整，请重试。") }
        return local
    }

    static func documents(_ urls: [URL], existing: [LocalFile]) async throws -> [LocalFile] {
        guard urls.count + existing.count <= FileLimits.count else {
            throw LinkError.message("一条消息最多添加 8 个附件。")
        }
        var remaining = FileLimits.bytes - existing.reduce(0) { $0 + $1.size }
        var files = [LocalFile]()
        for url in urls {
            try Task.checkCancellation()
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            var error: NSError?
            var result: Result<LocalFile, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { readable in
                result = Result { try copy(readable, remaining: remaining) }
            }
            guard let result, error == nil else { throw LinkError.message("无法读取文件，请确认它已下载到本机。") }
            let file = try result.get()
            remaining -= file.size
            files.append(file)
        }
        return files
    }
}

extension LocalFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { try copy($0.file, remaining: FileLimits.bytes) }
        FileRepresentation(importedContentType: .movie) { try copy($0.file, remaining: FileLimits.bytes) }
    }
}
