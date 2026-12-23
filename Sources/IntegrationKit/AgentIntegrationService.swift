import AgentHookKit
import AppCore
import Foundation

/// Bridges the UNIX socket protocol to the coordinator: applies the per-agent
/// event rules and translates events into lease begin / refresh / end.
@MainActor
public final class AgentIntegrationService {
    public private(set) var serverError: String?
    /// True when another KeepAwake process already owns the hook socket.
    public private(set) var anotherInstanceRunning = false
    public let socketPath: String

    /// Invoked when another process asks this instance to bring up its main
    /// window (second-launch singleton handoff, `keepawake://main`).
    public var onShowRequested: (@MainActor () -> Void)?

    private let coordinator: AwakeCoordinator
    private let settings: SettingsStore
    private let socketURL: URL
    private var server: AgentLeaseServer?

    public init(
        coordinator: AwakeCoordinator,
        settings: SettingsStore,
        socketURL: URL = SocketPath.defaultSocketURL()
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.socketURL = socketURL
        self.socketPath = socketURL.path
    }

    public var isListening: Bool {
        server?.isRunning ?? false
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
        if request.op == "ping" {
            return IPCResponse(ok: true, version: AppInfo.version)
        }
        if request.op == "show" {
            onShowRequested?()
            return IPCResponse(ok: true, version: AppInfo.version)
        }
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
            coordinator.beginAgentLease(
                key: key, agent: agent, pid: request.pid, pidStart: request.pidStart
            )
        case .refresh:
            coordinator.refreshAgentLease(
                key: key, agent: agent, pid: request.pid, pidStart: request.pidStart
            )
        case .end:
            coordinator.endAgentLease(key: key)
        case .ignore:
            break
        }

        return IPCResponse(ok: true, need: kind.need, version: AppInfo.version)
    }
}
