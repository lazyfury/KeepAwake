import AppCore
import SwiftUI
import ToolKit

/// "Agent Integrations" tool: installs and repairs the hooks that feed agent
/// lifecycle events into Agent Helper tools.
@MainActor
public final class AgentsTool: HelperTool {
    public let id = "agents"

    private let controller: AgentIntegrationsController

    public init(controller: AgentIntegrationsController) {
        self.controller = controller
    }

    public var name: String { L10n.t("Agent Integrations") }
    public var symbol: String { "puzzlepiece.extension" }

    public var summary: String {
        L10n.t("Connect AI coding agents so tools can react to their activity.")
    }

    public var status: ToolStatusSummary {
        let text: String
        if controller.detectedCount == 0 {
            text = L10n.t("No agents detected")
        } else {
            text = L10n.format("%d of %d agents connected", controller.installedCount, controller.detectedCount)
        }
        return ToolStatusSummary(
            isActive: controller.isListening && controller.installedCount > 0,
            text: text
        )
    }

    public var compactStatus: String {
        L10n.format("%d/%d connected", controller.installedCount, controller.detectedCount)
    }

    public var popoverSize: CGSize { AgentsPopoverView.contentSize }

    public func makePopoverPanel() -> AnyView {
        AnyView(AgentsPopoverView(controller: controller))
    }

    public func makeMainView() -> AnyView {
        AnyView(AgentsMainView(controller: controller))
    }

    public func makeSettingsView() -> AnyView {
        AnyView(AgentsMainView(controller: controller))
    }

    public func start() {
        controller.refresh()
    }
}
