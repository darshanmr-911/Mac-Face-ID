import Foundation
import Observation

struct RecognitionCommand: Equatable {
    enum Action: Equatable {
        case start
        case stop
    }

    var id: UUID
    var action: Action
}

@MainActor
@Observable
final class AppState {
    @ObservationIgnored lazy var scanPanel = ScanPanel()
    let camera = CameraService()

    private(set) var isRecognitionActive = false
    private(set) var pendingRecognitionCommand: RecognitionCommand?
    private(set) var launchAtLoginStatus: LaunchAtLoginStatus
    private(set) var launchAtLoginError: String?

    private let launchAtLoginService = LaunchAtLoginService()

    init() {
        launchAtLoginStatus = launchAtLoginService.status
    }

    func requestRecognitionStart() {
        pendingRecognitionCommand = RecognitionCommand(id: UUID(), action: .start)
    }

    func requestRecognitionStop() {
        pendingRecognitionCommand = RecognitionCommand(id: UUID(), action: .stop)
    }

    func consume(_ command: RecognitionCommand) {
        guard pendingRecognitionCommand == command else { return }
        pendingRecognitionCommand = nil
    }

    func setRecognitionActive(_ isActive: Bool) {
        isRecognitionActive = isActive
    }

    func setLaunchAtLogin(_ isEnabled: Bool) {
        launchAtLoginError = nil
        do {
            try launchAtLoginService.setEnabled(isEnabled)
            launchAtLoginStatus = launchAtLoginService.status
        } catch {
            launchAtLoginStatus = launchAtLoginService.status
            launchAtLoginError = error.localizedDescription
        }
    }
}

struct DemoSession: Equatable {
    let expires: ContinuousClock.Instant

    init(seconds: Int, now: ContinuousClock.Instant = .now) {
        expires = now.advanced(by: .seconds(seconds))
    }

    func valid(at now: ContinuousClock.Instant) -> Bool { now < expires }
}
