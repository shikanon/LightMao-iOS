import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import LightMao

@MainActor
final class ContentTests: XCTestCase {
    func testRecognizesPublicQRAndRejectsDownloadCode() async throws {
        func qr(_ text: String) throws -> Data {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(text.utf8)
            filter.correctionLevel = "M"
            let qr = try XCTUnwrap(filter.outputImage)
            let image = qr.composited(over: CIImage(color: .white))
                .cropped(to: qr.extent.insetBy(dx: -4, dy: -4))
                .transformed(by: CGAffineTransform(scaleX: 9, y: 9))
            return try XCTUnwrap(CIContext().pngRepresentation(of: image, format: .RGBA8,
                                                               colorSpace: CGColorSpaceCreateDeviceRGB()))
        }
        let code = "LM2|" + String(repeating: "9a", count: 32) + "|" + String(repeating: "b1", count: 32)
        let decoded = try await PairingQR.fromPhoto(qr(code))
        XCTAssertEqual(decoded, code)
        do {
            _ = try await PairingQR.fromPhoto(qr("https://example.invalid/download.apk"))
            XCTFail("Download QR accepted as an invitation")
        } catch {
            XCTAssertTrue(error is LinkError)
        }
    }

    func testMarkdownKeepsFormattingButDoesNotOpenExternalLinks() async throws {
        let source = """
        ## 清单
        - **第一项** 和 [预览](docs/一.md)
        - [远程链接](https://example.org/docs/一.md)

        > 提醒

        | 文件 | 个数 |
        | :-- | --: |
        | 图 | 3 |

        ~~~swift
        let x = 1
        ~~~
        """
        let parsed = try await MarkdownDocument.parse(source, files: ["docs/一.md"])
        let blocks = parsed.blocks
        XCTAssertTrue(blocks.contains { $0.style == .heading(2) })
        XCTAssertEqual(blocks.filter { $0.bullet != nil }.count, 2)
        XCTAssertTrue(blocks.contains { $0.quote })
        let grid = try XCTUnwrap(blocks.first { $0.style == .table })
        XCTAssertEqual(grid.rows.count, 2)
        XCTAssertEqual(grid.columns.count, 2)
        XCTAssertEqual(grid.rows.last?.values[1], AttributedString("3"))
        XCTAssertTrue(blocks.contains { $0.style == .code("swift") })
        let links = blocks.flatMap { $0.text.runs.compactMap(\.link) }
        XCTAssertEqual(links.map(\.absoluteString), ["lightmao-preview://file/0"])
        XCTAssertFalse(parsed.abbreviated)
    }

    func testOnlyUnambiguousLocalPathsArePreviewable() {
        let paths = ["a/文档.pdf", "b/文档.pdf", "docs/check list.md"]
        XCTAssertEqual(PreviewItem.resolve("./docs/check%20list.md", in: paths), paths.last)
        XCTAssertEqual(PreviewItem.resolve("/work/example/a/文档.pdf", in: paths), paths.first)
        XCTAssertEqual(PreviewItem.resolve("check list.md", in: paths), paths.last)
        for target in ["文档.pdf", "../a/文档.pdf", "https://example.com/a/文档.pdf", "file:///a/文档.pdf",
                       "javascript:alert(0)", "https%3A//example.com/a/文档.pdf", "//host/a/文档.pdf", "none.png"] {
            XCTAssertNil(PreviewItem.resolve(target, in: paths))
        }
    }

    func testAttachmentBoundsUseActualBytesAndUTF16() {
        XCTAssertNoThrow(try FileLimits.validate(sizes: [FileLimits.bytes]))
        XCTAssertNoThrow(try FileLimits.validate(sizes: Array(repeating: 1, count: 8)))
        XCTAssertThrowsError(try FileLimits.validate(sizes: Array(repeating: 1, count: 9)))
        XCTAssertThrowsError(try FileLimits.validate(sizes: [0]))
        XCTAssertThrowsError(try FileLimits.validate(sizes: [FileLimits.bytes, 1]))
        XCTAssertThrowsError(try FileLimits.validate(sizes: [Int.max]))
        let name = FileLimits.name(String(repeating: "🌄", count: 180) + ".png")
        XCTAssertLessThanOrEqual(name.utf16.count, 180)
        XCTAssertTrue(name.hasSuffix(".png"))
        XCTAssertFalse(FileLimits.name("/..\\photo\n.jpg").contains("/"))
        XCTAssertEqual(FileLimits.name(".."), "附件")
    }

    func testFilePickerMakesSnapshotAndRemovesTemporaryCopy() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: source) }
        let payload = Data("保留原件".utf8)
        try payload.write(to: source)
        var copies = try await LocalFile.documents([source], existing: [])
        let snapshot = copies[0].url
        XCTAssertNotEqual(source, snapshot)
        try Data().write(to: source)
        XCTAssertEqual(try Data(contentsOf: snapshot), payload)
        copies.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        do {
            _ = try await LocalFile.documents([source], existing: [])
            XCTFail("Empty document accepted")
        } catch { XCTAssertTrue(error is LinkError) }
    }

    func testBadAcknowledgementAndMalformedPreviewFailClosed() async throws {
        let testAPI = DesktopAPI(transport: BadTransfer())
        let data = Data(repeating: 0xEF, count: 65_537)
        let file = try LocalFile(name: "picture.png", size: data.count)
        try data.write(to: file.url)
        do {
            _ = try await testAPI.upload(session: "s", files: [file]) { _ in }
            XCTFail("Wrong offset acknowledged")
        } catch { XCTAssertTrue(error is LinkError) }
        let reply = Message(id: "m", role: "assistant", text: "", attachments: nil, files: ["a.txt", "b.txt"])
        for path in reply.manifest {
            let item = try XCTUnwrap(PreviewItem(session: "s", message: reply, path: path))
            do {
                _ = try await testAPI.preview(item) { _ in }
                XCTFail("Malformed content accepted")
            } catch { XCTAssertTrue(error is LinkError) }
        }
    }
}

private struct BadTransfer: CommandTransport {
    func request(_ action: Action, fields: [String: String]) async throws -> Data {
        if action == .upload { return Data(#"{"token":"t","offset":2}"#.utf8) }
        if fields["path"] == "a.txt" { return Data(#"{"data":"YQ==","token":"t","offset":0,"size":7000000}"#.utf8) }
        return Data(#"{"data":"YQ==","token":"t","offset":2,"size":4}"#.utf8)
    }
}
