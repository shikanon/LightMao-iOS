import SwiftUI

@main
struct LightMaoApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if let chat = model.chat {
                    ChatScreen(chat: chat, disconnect: model.disconnect)
                        .onChange(of: phase, initial: true) { _, value in
                            chat.setActive(value == .active)
                        }
                } else {
                    PairingView(model: model)
                }
            }
            .task { model.restore() }
        }
    }
}
