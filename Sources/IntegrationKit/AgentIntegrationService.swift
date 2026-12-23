import AgentHookKit
import AppCore
import Foundation

/// Owns the local UNIX socket and routes requests:
/// - `ping` / `show` are handled by the shell itself
/// - `event` requests are dispatched to the handler registered for
///   `request.tool` (default `keep-awake` for older CLIs)
@MainActor
public final class AgentIntegrationService {
    public private(set) var serverError: String?
    /// True when another Agent Helper process already owns the hook socket.
    public private(set) var anotherInstanceRunning = false
    public let socketPath: String

    /// Invoked when another process asks this instance to bring up its main
    /// window (second-launch singleton handoff, `agenthelper://main`).
    public var onShowRequested: (@MainActor () -> Void)?

    private let socketURL: URL
    private var server: AgentLeaseServer?
    private var handlers: [String: any AgentHookHandling] = [:]

    public init(socketURL: URL = SocketPath.defaultSocketURL()) {
        self.socketURL = socketURL
        self.socketPath = socketURL.path
    }

    public var isListening: Bool {
        server?.isRunning ?? false
    }

    /// Registers the handler for one tool id (e.g. `keep-awake`). Registering
    /// again replaces the previous handler.
    public func registerHandler(toolID: String, handler: any AgentHookHandling) {
        handlers[toolID] = handler
    }

    public func start() {
        guard server == nil else { return }
        let server = AgentLeaseServer(socketURL: socketURL) { [weak self] request in
            self?.handle(request) ?? IPCResponse(ok: false, error: "unavailable")
        }
        do {
            try server.start()
            self.server = server
            serverError = nil
        } catch {
            if let serverError = error as? AgentLeaseServer.ServerError, serverError == .alreadyRunning {
                anotherInstanceRunning = true
            }
            serverError = error.localizedDescription
        }
    }

    public func stop() {
        server?.stop()
        server = nil
    }

    public func handle(_ request: IPCRequest) -> IPCResponse {
        guard request.v == 1 else {
            return IPCResponse(ok: false, error: "unsupported version")
        }
        switch request.op {
        case "ping":
            return IPCResponse(ok: true, version: AppInfo.version)
        case "show":
            onShowRequested?()
            return IPCResponse(ok: true, version: AppInfo.version)
        case "event":
            guard let agent = request.agent, !agent.isEmpty,
                  let event = request.event, !event.isEmpty else {
                return IPCResponse(ok: false, error: "bad request")
            }
            _ = agent
            _ = event
            let toolID = (request.tool?.isEmpty == false) ? request.tool! : CLIPaths.keepAwakeToolID
            guard let handler = handlers[toolID] else {
                return IPCResponse(ok: true, need: "none", version: AppInfo.version)
            }
            return handler.handleHookRequest(request)
        case "human":
            let toolID = (request.tool?.isEmpty == false) ? request.tool! : CLIPaths.humanToolID
            guard let handler = handlers[toolID] else {
                return IPCResponse(ok: false, error: "Human help tool is unavailable")
            }
            return handler.handleHookRequest(request)
        default:
            return IPCResponse(ok: false, error: "bad request")
        }
    }
}
