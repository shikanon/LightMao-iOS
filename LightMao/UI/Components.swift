import SwiftUI

struct PrimaryAction: View {
    let title: String
    let symbol: String
    var busy = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if busy { ProgressView().tint(.white) }
                else { Image(systemName: symbol) }
                Text(title)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 24)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .modifier(ProminentButton())
        .tint(Color.sendBlue)
        .disabled(busy)
    }
}

private struct ProminentButton: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

struct CloseSheet: View {
    @Environment(\.dismiss) private var dismiss
    var action: (() -> Void)?
    var body: some View {
        Button("关闭", systemImage: "xmark") {
            if let action { action() } else { dismiss() }
        }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("close.sheet")
    }
}

struct AssistantAvatar: View {
    let size: CGFloat
    var body: some View {
        Image(.assistant)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct CatMark: View {
    let size: CGFloat
    var body: some View {
        Image(.moonCat).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder func floatingSurface<S: InsettableShape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.quaternary, lineWidth: 0.5))
        }
    }
}

extension Color {
    static let supporting = Color(uiColor: UIColor { traits in
        if traits.accessibilityContrast == .high { return .label }
        return traits.userInterfaceStyle == .dark ? UIColor(white: 0.81, alpha: 1)
                                                  : UIColor(white: 0.31, alpha: 1)
    })
    static let sendBlue = Color(red: 0.085, green: 0.345, blue: 0.90)
}
