import MouseCore
import SwiftUI

@main
struct PhoneApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.link.pairing == nil { PairingView(link: model.link) } else { ControlView(model: model) }
            }
            .tint(.indigo)
            .onChange(of: scenePhase, initial: true) { _, phase in model.setActive(phase == .active) }
        }
    }
}
