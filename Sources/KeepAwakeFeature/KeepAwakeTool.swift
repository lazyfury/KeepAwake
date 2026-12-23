import AgentHookKit
import AppCore
import SwiftUI
import ToolKit

/// Keep Awake as a tool hosted by Agent Helper: keeps the Mac awake manually or
/// while AI agents hold leases. Also the `AgentHookHandling` endpoint for the
/// `keep-awake` tool id.
@MainActor
public final class KeepAwakeTool: HelperTool, AgentHookHandling {
    public let id = "keep-awake"

    private let controller: AwakeController
    private let settings: SettingsStore

    public init(controller: AwakeController, settings: SettingsStore) {
        self.controller = controller
        self.settings = settings
    }

    // MARK: HelperTool

    public var name: String { L10n.t("Keep Awake") }
    public var symbol: String { "cup.and.saucer.fill" }
    public var summary: String {
        L10n.t("Keep your Mac awake manually or automatically while AI agents are working.")
    }

    public var status: ToolStatusSummary {
        ToolStatusSummary(isActive: controller.isActive, text: controller.headline)
    }

    public var compactStatus: String { controller.headline }

    public var menuBarTitle: String { controller.menuBarTitle }

    public var popoverSize: CGSize { AwakePanelView.contentSize }

    public func makePopoverPanel() -> AnyView {
        AnyView(AwakePanelView(controller: controller))
    }

    public func makeMainView() -> AnyView {
        AnyView(KeepAwakeMainView(controller: controller))
    }

    public func makeSettingsView() -> AnyView {
        AnyView(KeepAwakeSettingsView(controller: controller))
    }

    public func start() {
        controller.start()
    }

    public func stop() {
        controller.stop()
    }

    // MARK: AgentHookHandling

    /// Maps agent lifecycle events to lease begin / refresh / end.
    public func handleHookRequest(_ request: IPCRequest) -> IPCResponse {
        guard request.op == "event", let rawAgent = request.agent, let event = request.event else {
            return IPCResponse(ok: false, error: "bad request")
        }
        guard settings.agentsEnabled else {
            return IPCResponse(ok: true, need: "none", version: AppInfo.version)
        }

        let agent = AgentEventRules.normalizeAgent(rawAgent)
        let kind = AgentEventRules.kind(
            agent: agent,
            event: event,
            keepAwakeOnSessionStart: settings.keepAwakeOnSessionStart
        )

        let trimmed = request.session?.trimmingCharacters(in: .whitespacesAndNewlines)
        let session: String
        if let trimmed, !trimmed.isEmpty {
            session = String(trimmed.prefix(128))
        } else if let pid = request.pid {
            session = "pid-\(pid)"
        } else {
            session = "default"
        }
        let key = "\(agent):\(session)"

        switch kind {
        case .begin:
            controller.coordinator.beginAgentLease(
                key: key, agent: agent, pid: request.pid, pidStart: request.pidStart
            )
        case .refresh:
            controller.coordinator.refreshAgentLease(
                key: key, agent: agent, pid: request.pid, pidStart: request.pidStart
            )
        case .end:
            controller.coordinator.endAgentLease(key: key)
        case .ignore:
            break
        }

        return IPCResponse(ok: true, need: kind.need, version: AppInfo.version)
    }
}
