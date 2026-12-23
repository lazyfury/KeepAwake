import AppCore
import Observation
import PowerKit

/// App-level shell state that is not tied to a single tool.
@MainActor
@Observable
final class ShellController {
    @ObservationIgnored private let launchAtLogin: LaunchAtLoginService

    var launchAtLoginEnabled = false
    var launchAtLoginRequiresApproval = false
    var launchAtLoginError: String?

    init(launchAtLogin: LaunchAtLoginService) {
        self.launchAtLogin = launchAtLogin
    }

    func refresh() {
        launchAtLoginEnabled = launchAtLogin.isEnabled
        launchAtLoginRequiresApproval = launchAtLogin.requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLogin.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = L10n.format("Could not update login item: %@", error.localizedDescription)
        }
        refresh()
    }
}
