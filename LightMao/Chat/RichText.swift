import SwiftUI

struct RichText: View {
    let text: String
    var files: [String] = []
    var open: (String) -> Void = { _ in }
    @State private var document: MarkdownDocument?

    private struct Input: Hashable {
        let text: String
        let files: [String]
    }

    var body: some View {
        Group {
            if let document {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(document.blocks) { block in
                        HStack(alignment: .top, spacing: 7) {
                            if let bullet = block.bullet { Text(bullet).foregroundStyle(Color.supporting) }
                            content(block)
                        }
                        .padding(.leading, CGFloat(max(min(block.indentation, 5) - 1, 0) * 14))
                        .padding(.leading, block.quote ? 12 : 0)
                        .overlay(alignment: .leading) {
                            if block.quote { Capsule().fill(.tint.opacity(0.6)).frame(width: 3) }
                        }
                    }
                    if document.abbreviated {
                        Text("内容较长，请在电脑查看完整排版。").font(.footnote).foregroundStyle(Color.supporting)
                    }
                }
            } else { Text(verbatim: text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "lightmao-preview", url.host == "file",
                  let i = Int(url.lastPathComponent), files.indices.contains(i) else { return .discarded }
            open(files[i])
            return .handled
        })
        .task(id: Input(text: text, files: files)) {
            let parsed = try? await MarkdownDocument.parse(text, files: files)
            guard !Task.isCancelled else { return }
            document = parsed?.blocks.isEmpty == false ? parsed : nil
        }
    }

    @ViewBuilder
    private func content(_ block: MarkdownDocument.Block) -> some View {
        switch block.style {
        case .paragraph:
            Text(block.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        case .heading(let level):
            Text(block.text).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
        case .rule:
            Divider()
        case .code(let language):
            let raw = String(block.text.characters)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language ?? "代码").font(.caption.monospaced()).foregroundStyle(Color.supporting)
                    Spacer()
                    CopyButton(raw: raw)
                }.padding(.leading, 14)
                ScrollView(.horizontal) {
                    Text(verbatim: raw.hasSuffix("\n") ? String(raw.dropLast()) : raw)
                        .font(.subheadline.monospaced()).fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 14).padding(.bottom, 14)
                }
            }.background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 14))
        case .table:
            MarkdownTable(block: block)
        }
    }
}

private struct MarkdownTable: View {
    let block: MarkdownDocument.Block
    private let radius: CGFloat = 12

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(block.rows) { row in
                    GridRow {
                        ForEach(block.columns.indices, id: \.self) { i in
                            Text(row.values[i] ?? AttributedString(""))
                                .font(.subheadline.weight(row.header ? .semibold : .regular))
                                .frame(minWidth: 56, maxWidth: 210, alignment: alignment(i))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10).padding(.vertical, 10)
                                .frame(minHeight: 44)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(row.header ? .isHeader : [])
                    .background(row.header ? Color(uiColor: .secondarySystemBackground) : .clear)
                    .overlay(alignment: .bottom) { if row.id != block.rows.last?.id { Divider() } }
                }
            }
            .textSelection(.disabled)
            .clipShape(.rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.quaternary, lineWidth: 1))
            .padding(.bottom, 3)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func alignment(_ index: Int) -> Alignment {
        switch block.columns[index].alignment {
        case .right: .trailing
        case .center: .center
        default: .leading
        }
    }
}

struct CopyButton: View {
    let raw: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = raw
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.subheadline).foregroundStyle(copied ? Color.green : .supporting)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "已复制" : "复制回复")
        .sensoryFeedback(.success, trigger: copied) { _, next in next }
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
        }
    }
}
