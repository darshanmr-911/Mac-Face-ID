import AppKit
import SwiftUI

struct MenuBarView: View {
    @AppStorage("floatingScan") private var floatingScan = true
    let appState: AppState

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("MacFace AI")
            .font(.headline)

        Label(
            appState.camera.dashboardStatus,
            systemImage: appState.camera.status == .running ? "video.fill" : "video"
        )

        Label(
            appState.isRecognitionActive ? "Recognition is active" : "Recognition is stopped",
            systemImage: appState.isRecognitionActive ? "viewfinder" : "viewfinder.circle"
        )

        Divider()

        Button(appState.isRecognitionActive ? "Stop Recognition" : "Start Recognition") {
            if appState.isRecognitionActive {
                appState.requestRecognitionStop()
            } else {
                appState.requestRecognitionStart()
                openWindow(id: "dashboard")
            }
        }

        Toggle("Floating scan guidance", isOn: $floatingScan)

        Button("Open Dashboard") {
            openWindow(id: "dashboard")
        }

        Divider()

        Button(appState.launchAtLoginStatus == .enabled ? "Disable Launch at Login" : "Enable Launch at Login") {
            appState.setLaunchAtLogin(appState.launchAtLoginStatus != .enabled)
        }
        .disabled(appState.launchAtLoginStatus == .unavailable)

        if appState.launchAtLoginStatus == .needsApproval {
            Text("Allow MacFace AI in System Settings > General > Login Items.")
        } else {
            Text("Launch at login: \(appState.launchAtLoginStatus.title)")
        }

        if let error = appState.launchAtLoginError {
            Text("Launch at login could not be changed: \(error)")
        }

        Divider()

        Button("Quit MacFace AI") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
