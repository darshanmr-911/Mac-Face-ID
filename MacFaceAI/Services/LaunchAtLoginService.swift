import ServiceManagement

enum LaunchAtLoginStatus: Equatable {
    case enabled
    case needsApproval
    case disabled
    case unavailable

    var title: String {
        switch self {
        case .enabled:
            "On"
        case .needsApproval:
            "Needs approval"
        case .disabled:
            "Off"
        case .unavailable:
            "Unavailable"
        }
    }
}

struct LaunchAtLoginService {
    var status: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            .enabled
        case .requiresApproval:
            .needsApproval
        case .notRegistered:
            .disabled
        case .notFound:
            .unavailable
        @unknown default:
            .unavailable
        }
    }

    func setEnabled(_ isEnabled: Bool) throws {
        let service = SMAppService.mainApp
        if isEnabled {
            guard service.status != .enabled else { return }
            try service.register()
        } else {
            guard service.status == .enabled || service.status == .requiresApproval else { return }
            try service.unregister()
        }
    }
}
