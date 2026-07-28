import Foundation
import ServiceManagement

@MainActor
final class LoginItemController {
    private(set) var errorMessage: String?

    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    var statusMessage: String? {
        switch SMAppService.mainApp.status {
        case .enabled, .notRegistered:
            return nil
        case .requiresApproval:
            return "Allow MonoRoute under Login Items in System Settings."
        case .notFound:
            return nil
        @unknown default:
            return "Login item status is unavailable."
        }
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
