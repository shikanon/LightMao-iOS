import SwiftUI

/// Drawn at the device's scale so that the screens and aluminium rims stay sharp.
struct ConnectionArtwork: View {
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 300
            ZStack {
                Circle()
                    .fill(.blue.opacity(dark ? 0.22 : 0.11))
                    .blur(radius: 48)
                    .frame(width: 235)
                    .offset(y: -10)
                Ellipse().fill(.black.opacity(dark ? 0.65 : 0.18))
                    .blur(radius: 5).frame(width: 268, height: 9).offset(x: -3, y: 65)
                notebook.offset(x: -12, y: -4)
                handset.offset(x: 94, y: 19)
            }
            .frame(width: 300, height: 188)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .aspectRatio(300 / 188, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var notebook: some View {
        VStack(spacing: -2) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(white: 0.085))
                .overlay {
                    ZStack {
                        LinearGradient(colors: [
                            Color(red: 0.53, green: 0.77, blue: 1),
                            Color(red: 0.22, green: 0.43, blue: 0.99),
                            Color(red: 0.36, green: 0.24, blue: 0.86)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Ellipse()
                            .fill(LinearGradient(colors: [.cyan.opacity(0.9), .indigo.opacity(0.35)],
                                                 startPoint: .topLeading, endPoint: .bottom))
                            .frame(width: 279, height: 120).rotationEffect(.degrees(-28)).offset(x: -64, y: -43)
                        Ellipse()
                            .fill(LinearGradient(colors: [.white.opacity(0.42), .blue.opacity(0.14), .clear],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: 292, height: 110).rotationEffect(.degrees(-22)).offset(x: 24, y: 49)
                        Ellipse()
                            .fill(LinearGradient(colors: [.purple.opacity(0.35), .indigo, .blue],
                                                 startPoint: .topTrailing, endPoint: .bottomLeading))
                            .frame(width: 234, height: 97).rotationEffect(.degrees(-30)).offset(x: 54, y: 67)
                        CatMark(size: 73).foregroundStyle(.white)
                            .shadow(color: .indigo.opacity(0.3), radius: 4, y: 2)
                    }
                    .frame(width: 212, height: 134)
                    .clipShape(.rect(cornerRadius: 7))
                    .overlay(alignment: .top) {
                        UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                            .fill(Color(white: 0.085)).frame(width: 34, height: 6)
                    }
                }
                .frame(width: 221, height: 144)
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(.linearGradient(
                    colors: [.white, .gray, .white, .gray], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.7))
            UnevenRoundedRectangle(topLeadingRadius: 1, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 1)
                .fill(.linearGradient(colors: [.gray, Color(white: 0.94), Color(white: 0.68), .white, .gray],
                                      startPoint: .leading, endPoint: .trailing))
                .overlay(alignment: .top) {
                    Capsule().fill(.black.opacity(0.27)).frame(width: 42, height: 3)
                }
                .overlay(.linearGradient(colors: [.clear, .black.opacity(0.24)], startPoint: .center, endPoint: .bottom))
                .frame(width: 264, height: 8)
        }
    }

    private var handset: some View {
        let rim = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return ZStack {
            rim.fill(.black)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.linearGradient(colors: [.white, Color(red: 0.86, green: 0.92, blue: 1)],
                                      startPoint: .top, endPoint: .bottom))
                .padding(3)
            Capsule().fill(.black).frame(width: 20, height: 6).offset(y: -55)
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.blue, .indigo)
        }
        .frame(width: 65, height: 130)
        .overlay(rim.stroke(.linearGradient(colors: [.white, .gray, .white, .gray],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.9))
        .shadow(color: .black.opacity(0.23), radius: 6, x: -3, y: 3)
    }
}
