import AppCore
import Foundation

public enum AgentEventKind: String, Sendable, Equatable {
    case begin
    case refresh
    case end
    case ignore

    /// Value returned to the CLI in the IPC response (debugging aid).
    public var need: String {
        switch self {
        case .begin: return "acquire"
        case .refresh: return "refresh"
        case .end: return "release"
        case .ignore: return "none"
        }
    }
}

/// Per-agent event → lease action mapping. Lives in the app so that updating a
/// mapping never requires rewriting user hook configuration.
public enum AgentEventRules {
    public static func normalizeAgent(_ raw: String) -> String {
        switch raw.lowercased() {
        case "codex", "codex-cli", "codexcli":
            return "codex"
        case "pi", "pi-coding-agent", "pi-coding":
            return "pi"
        case "opencode":
            return "opencode"
        case "claude", "claude-code", "claudecode":
            return "claude-code"
        default:
            return raw.lowercased()
        }
    }

    public static func displayName(for agent: String) -> String {
        switch normalizeAgent(agent) {
        case "codex": return "Codex"
        case "pi": return "pi"
        case "opencode": return "OpenCode"
        case "claude-code": return "Claude Code"
        default: return agent
        }
    }

    /// Executable basenames used by the CLI to walk up the process ancestry and
    /// find the agent process (used for liveness probing).
    public static func processHints(for agent: String) -> [String] {
        switch normalizeAgent(agent) {
        case "codex": return ["codex"]
        case "pi": return ["pi"]
        case "opencode": return ["opencode"]
        case "claude-code": return ["claude"]
        default: return []
        }
    }

    private static let codexBegin: Set<String> = ["UserPromptSubmit"]
    private static let codexRefresh: Set<String> = [
        "PreToolUse", "PostToolUse", "PreModelRequest", "PostModelRequest",
        "SubagentStart", "SubagentStop",
    ]
    private static let codexEnd: Set<String> = ["Stop", "Interrupt", "SessionEnd"]

    private static let claudeBegin: Set<String> = ["UserPromptSubmit"]
    private static let claudeRefresh: Set<String> = ["PreToolUse", "PostToolUse"]
    private static let claudeEnd: Set<String> = ["Stop", "SessionEnd"]

    private static let piBegin: Set<String> = ["agent_start"]
    private static let piRefresh: Set<String> = [
        "tool_execution_start", "tool_execution_end", "turn_start", "turn_end",
    ]
    private static let piEnd: Set<String> = ["agent_settled", "session_shutdown", "session_end"]

    private static let opencodeBegin: Set<String> = ["session_busy", "session.status.busy"]
    private static let opencodeRefresh: Set<String> = ["session_refresh", "tool_execution_start", "tool_execution_end"]
    private static let opencodeEnd: Set<String> = ["session_idle", "session.status.idle"]

    public static func kind(
        agent rawAgent: String,
        event: String,
        keepAwakeOnSessionStart: Bool = false
    ) -> AgentEventKind {
        let agent = normalizeAgent(rawAgent)
        if event == "SessionStart" {
            switch agent {
            case "codex", "claude-code":
                return keepAwakeOnSessionStart ? .begin : .ignore
            default:
                return .ignore
            }
        }
        switch agent {
        case "codex":
            if codexBegin.contains(event) { return .begin }
            if codexRefresh.contains(event) { return .refresh }
            if codexEnd.contains(event) { return .end }
            return .ignore
        case "claude-code":
            if claudeBegin.contains(event) { return .begin }
            if claudeRefresh.contains(event) { return .refresh }
            if claudeEnd.contains(event) { return .end }
            return .ignore
        case "pi":
            if piBegin.contains(event) { return .begin }
            if piRefresh.contains(event) { return .refresh }
            if piEnd.contains(event) { return .end }
            return .ignore
        case "opencode":
            if opencodeBegin.contains(event) { return .begin }
            if opencodeRefresh.contains(event) { return .refresh }
            if opencodeEnd.contains(event) { return .end }
            return .ignore
        default:
            return .ignore
        }
    }
}
