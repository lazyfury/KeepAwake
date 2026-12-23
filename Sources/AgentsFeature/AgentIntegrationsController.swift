import AgentHookKit
import AppCore
import IntegrationKit
import Observation

/// Manages the agent hook integrations (installation, status, socket health).
@MainActor
@Observable
public final class AgentIntegrationsController {
    public let installers: HookInstallerRegistry
    @ObservationIgnored private let integration: AgentIntegrationService

    public private(set) var cliPath: String
    public private(set) var statuses: [AgentHookStatus]
    public var message: String?

    public init(
        integration: AgentIntegrationService,
        installers: HookInstallerRegistry = .standard()
    ) {
        self.integration = integration
        self.installers = installers
        let path = CLIPaths.currentCLIPath()
        self.cliPath = path
        self.statuses = installers.statuses(cliPath: path)
    }

    public var socketPath: String { integration.socketPath }
    public var isListening: Bool { integration.isListening }
    public var serverError: String? { integration.serverError }

    public var installedCount: Int {
        statuses.filter { $0.state == .installed }.count
    }

    public var detectedCount: Int {
        statuses.filter { $0.state != .detectedAbsent }.count
    }

    public func refresh() {
        cliPath = CLIPaths.currentCLIPath()
        statuses = installers.statuses(cliPath: cliPath)
    }

    public func install(agent: String) {
        guard let installer = installers.installer(for: agent) else { return }
        cliPath = CLIPaths.currentCLIPath()
        do {
            try installer.install(cliPath: cliPath)
            message = L10n.format("%@ hooks installed.", installer.displayName)
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    public func uninstall(agent: String) {
        guard let installer = installers.installer(for: agent) else { return }
        do {
            try installer.uninstall()
            message = L10n.format("%@ hooks removed.", installer.displayName)
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }
}
