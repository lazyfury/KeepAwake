import AgentHookKit
import AppCore
import Foundation
import IntegrationKit
import PowerKit

/// Composition root: builds the object graph once for the app process.
@MainActor
public final class AppEnvironment {
    public let settings: SettingsStore
    public let coordinator: AwakeCoordinator
    public let integration: AgentIntegrationService
    public let controller: AwakeController
    public let driver: IOPMAssertionDriver

    public init(socketURL: URL = SocketPath.defaultSocketURL()) {
        let settings = SettingsStore()
        self.settings = settings

        let clock = SystemClock()
        let driver = IOPMAssertionDriver()
        self.driver = driver
        let power = PowerSourceMonitor()
        let notifier = NotificationService()

        let coordinator = AwakeCoordinator(
            driver: driver,
            power: power,
            clock: clock,
            notifier: notifier,
            settings: { settings.snapshot },
            isProcessAlive: { pid, start in ProcessProbe.isAlive(pid: pid, startTime: start) }
        )
        self.coordinator = coordinator

        let integration = AgentIntegrationService(
            coordinator: coordinator,
            settings: settings,
            socketURL: socketURL
        )
        self.integration = integration

        self.controller = AwakeController(
            coordinator: coordinator,
            settings: settings,
            integration: integration,
            power: power,
            clock: clock,
            driver: driver,
            launchAtLogin: LaunchAtLoginService(),
            installers: HookInstallerRegistry.standard()
        )
    }
}
