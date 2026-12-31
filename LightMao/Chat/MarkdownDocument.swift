import Foundation

/// Foundation's Markdown parser exposes block hierarchy as presentation intents.
/// Convert those to native text, lists, code and tables, without a web view.
struct MarkdownDocument: Sendable {
    static let formattedBytes = 192 * 1024
    private static let maxTableCells = 1800

    struct Block: Identifiable, Sendable {
        enum Style: Sendable, Equatable {
            case paragraph, heading(Int), code(String?), rule, table
        }

        let id: Int
        var style = Style.paragraph
        var text = AttributedString()
        var indentation = 0
        var quote = false
        var bullet: String?
        var rows: [Row] = []
        var columns: [PresentationIntent.TableColumn] = []
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let header: Bool
        var values: [Int: AttributedString] = [:]
    }

    let blocks: [Block]
    let abbreviated: Bool

    static func parse(_ raw: String, files: [String]) async throws -> MarkdownDocument {
        try Task.checkCancellation()
        guard raw.utf8.count <= formattedBytes else { throw LinkError.tooLarge }
        let string = try AttributedString(markdown: raw, options: .init(interpretedSyntax: .full))
        var blocks: [Block] = []
        var current: Block?
        var lastListItem: Int?
        var units = 0
        var cells = 0
        var clipped = false
        for run in string.runs {
            try Task.checkCancellation()
            units += 1
            guard blocks.count < 1200, units <= 6000 else { clipped = true; break }
            let components = run.presentationIntent?.components ?? []
            let cell = components.first
            let table = components.first { if case .table = $0.kind { true } else { false } }
            let key = (table ?? cell)?.identity ?? 0
            if current?.id != key {
                if let block = current { blocks.append(block) }
                var block = Block(id: key)
                var item: (index: Int, id: Int)?
                var ordered: Bool?
                for part in components {
                    switch part.kind {
                    case .header(let level): block.style = .heading(level)
                    case .thematicBreak: block.style = .rule
                    case .codeBlock(let syntax): block.style = .code(syntax)
                    case .blockQuote: block.quote = true
                    case .listItem(let ordinal):
                        if item == nil { item = (ordinal, part.identity) }
                        block.indentation += 1
                    case .orderedList: if ordered == nil { ordered = true }
                    case .unorderedList: if ordered == nil { ordered = false }
                    case .table(let columns):
                        block.style = .table
                        block.columns = columns
                    default: break
                    }
                }
                if let item, lastListItem != item.id {
                    block.bullet = ordered == true ? "\(item.index)." : "•"
                    lastListItem = item.id
                }
                current = block
            }
            let intent = run.inlinePresentationIntent
            let lineBreak = intent?.contains(.softBreak) == true || intent?.contains(.lineBreak) == true
            let piece = lineBreak ? "\n" : String(string[run.range].characters)
            var text = AttributedString(piece)
            if !lineBreak { text.inlinePresentationIntent = intent }
            // Drop all remote URLs and image references. Only synthesize links
            // for manifest entries; the original markup is never opened directly.
            let target = run.link?.absoluteString ?? run.imageURL?.absoluteString ??
                (intent?.contains(.code) == true ? piece : nil)
            if !files.isEmpty, let target, let path = PreviewItem.resolve(target, in: files),
               let index = files.firstIndex(of: path) {
                text.link = URL(string: "lightmao-preview://file/\(index)")
            }

            if table != nil, case .tableCell(let column) = cell?.kind, components.count > 1 {
                let row = components[1]
                if current?.rows.last?.id != row.identity {
                    cells += current?.columns.count ?? 0
                    guard cells <= maxTableCells else { clipped = true; break }
                    let header: Bool
                    if case .tableHeaderRow = row.kind { header = true } else { header = false }
                    current?.rows.append(Row(id: row.identity, header: header))
                }
                if let i = current?.rows.indices.last {
                    current?.rows[i].values[column, default: AttributedString()].append(text)
                }
            } else {
                current?.text.append(text)
            }
        }
        if let current { blocks.append(current) }
        return MarkdownDocument(blocks: blocks, abbreviated: clipped)
    }
}
