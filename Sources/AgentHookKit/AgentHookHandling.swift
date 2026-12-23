import Foundation

/// Implemented by tools that consume agent lifecycle events (Keep Awake being
/// the first). `AgentIntegrationService` routes IPC `event` requests to the
/// handler registered under `request.tool` (default `keep-awake`).
@MainActor
public protocol AgentHookHandling: AnyObject {
    func handleHookRequest(_ request: IPCRequest) -> IPCResponse
}
