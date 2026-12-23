import AgentHookKit
import AppCore
import SwiftUI
import ToolKit

/// Human Help as a tool hosted by Agent Helper: lets an AI agent ask the human
/// to click/verify something and shows a floating guidance card at the target
/// screen position. Also the `AgentHookHandling` endpoint for the `human` tool id.
@MainActor
public final class HumanHelpTool: HelperTool, AgentHookHandling {
    public let id = CLIPaths.humanToolID

    private let controller: HumanHelpController

    public init(controller: HumanHelpController) {
        self.controller = controller
    }

    // MARK: HelperTool

    public var name: String { L10n.t("Human Help") }
    public var symbol: String { "hand.point.up.left.fill" }
    public var summary: String {
        L10n.t("Ask the human to click, verify, or test something on screen.")
    }

    public var status: ToolStatusSummary {
        if let active = controller.active, let request = active.request {
            let text = request.title?.isEmpty == false
                ? request.title!
                : L10n.format("%d waiting", controller.waitCount)
            return ToolStatusSummary(isActive: true, text: text)
        }
        return ToolStatusSummary(isActive: false, text: L10n.t("No help requests right now."))
    }

    public var popoverSize: CGSize { HumanHelpPopoverView.contentSize }

    public func makePopoverPanel() -> AnyView {
        AnyView(HumanHelpPopoverView(controller: controller))
    }

    public func makeMainView() -> AnyView {
        AnyView(HumanHelpMainView(controller: controller))
    }

    public func start() {
        controller.start()
    }

    public func stop() {
        controller.stop()
    }

    // MARK: AgentHookHandling

    public func handleHookRequest(_ request: IPCRequest) -> IPCResponse {
        guard request.op == "human" else {
            return IPCResponse(ok: false, error: "bad request")
        }
        switch request.action {
        case "request":
            guard let humanRequest = request.humanRequest else {
                return IPCResponse(ok: false, error: "missing human request")
            }
            guard let status = controller.submit(humanRequest) else {
                return IPCResponse(ok: false, error: "message is empty")
            }
            return IPCResponse(ok: true, version: AppInfo.version, humanHelp: status)
        case "status":
            guard let id = request.requestID, !id.isEmpty else {
                return IPCResponse(ok: false, error: "missing request id")
            }
            guard let status = controller.status(id: id) else {
                return IPCResponse(ok: false, error: "unknown request id")
            }
            return IPCResponse(ok: true, version: AppInfo.version, humanHelp: status)
        case "cancel":
            guard let id = request.requestID, !id.isEmpty else {
                return IPCResponse(ok: false, error: "missing request id")
            }
            guard let status = controller.cancel(id: id) else {
                return IPCResponse(ok: false, error: "unknown request id")
            }
            return IPCResponse(ok: true, version: AppInfo.version, humanHelp: status)
        default:
            return IPCResponse(ok: false, error: "unknown action")
        }
    }
}
