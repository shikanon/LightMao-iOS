import SwiftUI

struct DecisionCard: View {
    let decision: Decision
    let run: String
    let chat: ChatStore
    @State private var selected: Int?
    @State private var other = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("等待你选择", systemImage: "questionmark.bubble.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
            Text(decision.question).font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(decision.choices) { item in
                    option(item.label, index: item.id)
                    Divider()
                }
                option("其他", index: -1)
                if selected == -1 {
                    TextField("输入你的想法或具体要求", text: $other, axis: .vertical)
                        .lineLimit(2...5).focused($focused).padding(12)
                        .background(Color(uiColor: .systemBackground), in: .rect(cornerRadius: 12))
                        .accessibilityIdentifier("choice.custom")
                    if other.utf16.count > 4000 {
                        Text("自填回答最多 4000 字").font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            Text("仅用于本次选择。权限审批仍需在电脑上完成。")
                .font(.footnote).foregroundStyle(Color.supporting)
            Button {
                guard let selected else { return }
                focused = false
                chat.answer(selected == -1 ? .custom(other) : .option(selected), to: decision, run: run)
            } label: {
                Text("确认并继续").font(.headline).frame(maxWidth: .infinity)
            }
            .controlSize(.large).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Color.sendBlue)
            .disabled(selected == nil || (selected == -1 && !(1...4000).contains(other.trimmed.utf16.count)))
            .accessibilityIdentifier("choice.confirm")
        }
        .disabled(chat.operation != nil || chat.needsRefresh)
        .padding(17)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 23))
    }

    private func option(_ title: String, index: Int) -> some View {
        Button {
            selected = index
            focused = index == -1
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected == index ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected == index ? Color.accentColor : Color.supporting)
                    .font(.title3)
                Text(title).multilineTextAlignment(.leading).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == index ? .isSelected : [])
        .accessibilityIdentifier("choice.\(index)")
    }
}
