import SwiftUI

@main
struct LocsimApp: App {
    @StateObject private var model = LocsimModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, value in model.sceneChanged(value) }
        }
    }
}
