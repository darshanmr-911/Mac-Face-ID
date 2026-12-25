import SwiftUI

@main
struct MacFaceAIApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        Window("MacFace AI", id: "dashboard") {
            ContentView()
                .environment(appState)
        }

        MenuBarExtra("MacFace AI", systemImage: "faceid") {
            MenuBarView(appState: appState)
        }
        .menuBarExtraStyle(.menu)
    }
}
