import AppCore
import Foundation

/// CLI/MCP-side client for the `human` tool: submits a help request to the
/// running Agent Helper app over the local socket and waits for the human's
/// answer (polls the ticket state every 250 ms; the app never blocks its own
/// event loop).
public enum HumanHelpClient {
    public struct Result: Sendable, Equatable {
        public var status: HumanHelpStatus?
        public var error: String?

        public init(status: HumanHelpStatus? = nil, error: String? = nil) {
            self.status = status
            self.error = error
        }
    }

    public static let pollIntervalMs = 250

    /// Sends a request and blocks until the human completes/cancels it, the
    /// request times out, or the app can no longer be reached.
    public static func ask(
        _ rawRequest: HumanHelpRequest,
        launchIfNeeded: Bool = true,
        pollIntervalMs: Int = HumanHelpClient.pollIntervalMs
    ) -> Result {
        guard let request = rawRequest.normalized() else {
            return Result(error: "instruction message is empty")
        }

        let submitRequest = IPCRequest(
            op: "human",
            tool: CLIPaths.humanToolID,
            action: "request",
            humanRequest: request
        )
        guard let submitted = submitWithRetry(submitRequest, launchIfNeeded: launchIfNeeded) else {
            return Result(error: "Agent Helper app is not reachable")
        }
        guard submitted.ok, let initial = submitted.humanHelp else {
            return Result(error: submitted.error ?? "Agent Helper rejected the request")
        }

        let timeout = request.effectiveTimeout
        let deadline = Date().addingTimeInterval(timeout + 15)
        var consecutiveFailures = 0
        while Date() < deadline {
            if initial.state != .pending {
                return Result(status: initial)
            }
            Thread.sleep(forTimeInterval: Double(max(20, pollIntervalMs)) / 1000.0)
            let statusRequest = IPCRequest(
                op: "human",
                tool: CLIPaths.humanToolID,
                action: "status",
                requestID: initial.id
            )
            let result = HookClient.send(statusRequest, to: SocketPath.candidateSocketURLs(), timeoutMs: 600)
            if let response = result.response, response.ok, let status = response.humanHelp {
                consecutiveFailures = 0
                if status.state != .pending {
                    return Result(status: status)
                }
            } else {
                consecutiveFailures += 1
                // ~2 seconds without a reply: the app probably quit.
                if consecutiveFailures >= 8 {
                    return Result(error: "Lost connection to Agent Helper while waiting for the human")
                }
            }
        }

        // Best effort: withdraw the still-pending request from the UI.
        let cancel = IPCRequest(
            op: "human",
            tool: CLIPaths.humanToolID,
            action: "cancel",
            requestID: initial.id
        )
        let cancelled = HookClient.send(cancel, to: SocketPath.candidateSocketURLs(), timeoutMs: 500)
        if let status = cancelled.response?.humanHelp {
            return Result(status: status)
        }
        return Result(error: "Timed out waiting for the human")
    }

    public static func status(id: String) -> Result {
        let request = IPCRequest(
            op: "human",
            tool: CLIPaths.humanToolID,
            action: "status",
            requestID: id
        )
        let result = HookClient.send(request, to: SocketPath.candidateSocketURLs(), timeoutMs: 800)
        if let response = result.response {
            if response.ok, let status = response.humanHelp {
                return Result(status: status)
            }
            return Result(error: response.error ?? "request not found")
        }
        return Result(error: "Agent Helper app is not reachable")
    }

    public static func cancel(id: String) -> Result {
        let request = IPCRequest(
            op: "human",
            tool: CLIPaths.humanToolID,
            action: "cancel",
            requestID: id
        )
        let result = HookClient.send(request, to: SocketPath.candidateSocketURLs(), timeoutMs: 800)
        if let response = result.response {
            if response.ok, let status = response.humanHelp {
                return Result(status: status)
            }
            return Result(error: response.error ?? "request not found")
        }
        return Result(error: "Agent Helper app is not reachable")
    }

    /// Retries the initial submission for a few seconds while a freshly
    /// launched app starts listening on the socket.
    private static func submitWithRetry(_ request: IPCRequest, launchIfNeeded: Bool) -> IPCResponse? {
        let deadline = Date().addingTimeInterval(6)
        var launched = false
        while Date() < deadline {
            let result = HookClient.send(request, to: SocketPath.candidateSocketURLs(), timeoutMs: 700)
            if let response = result.response {
                return response
            }
            if launchIfNeeded, !launched {
                // Only launch after a failed attempt, so a running app is never
                // asked to reopen (which would pop its main window).
                launched = true
                _ = AppLauncher.launchIfPossible(rateLimitInterval: 0)
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }
}
