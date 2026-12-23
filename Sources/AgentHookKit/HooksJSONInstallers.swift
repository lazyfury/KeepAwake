import AppCore
import Foundation

/// Codex CLI hooks live in `~/.codex/hooks.json`. New hooks must be reviewed and
/// trusted in the Codex TUI; the installer never forges `trusted_hash`.
public struct CodexHooksInstaller: HookInstaller {
    public let agent = "codex"
    public let displayName = "Codex"
    public let toolID: String

    public static let events = [
        "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd", "Interrupt",
    ]

    public init(toolID: String = CLIPaths.keepAwakeToolID) {
        self.toolID = toolID
    }

    public func hooksURL(home: URL) -> URL {
        home.appendingPathComponent(".codex/hooks.json")
    }

    public func isDetected(home: URL) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex").path)
    }

    public func status(cliPath: String, home: URL) -> AgentHookStatus {
        guard isDetected(home: home) else {
            return AgentHookStatus(agent: agent, displayName: displayName, state: .detectedAbsent)
        }
        let fileURL = hooksURL(home: home)
        let installed = HooksJSONMerger.isInstalled(
            events: Self.events, agent: agent, tool: toolID, cliPath: cliPath, fileURL: fileURL
        )
        if installed {
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .installed,
                detail: L10n.t("Open Codex once and choose Trust if it asks to review hooks."),
                needsAttention: true
            )
        }
        if HooksJSONMerger.hasAnyHook(agent: agent, tool: toolID, fileURL: fileURL) {
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .notInstalled,
                detail: L10n.t("Hooks point to another Agent Helper location. Reinstall to update the command path.")
            )
        }
        return AgentHookStatus(agent: agent, displayName: displayName, state: .notInstalled)
    }

    public func install(cliPath: String, home: URL) throws {
        try HooksJSONMerger.install(
            events: Self.events,
            agent: agent,
            tool: toolID,
            cliPath: cliPath,
            fileURL: hooksURL(home: home)
        )
    }

    public func uninstall(home: URL) throws {
        try HooksJSONMerger.uninstall(
            events: Self.events, agent: agent, tool: toolID, fileURL: hooksURL(home: home)
        )
    }
}

/// Claude Code hooks live in `~/.claude/settings.json` with the same shape.
public struct ClaudeHooksInstaller: HookInstaller {
    public let agent = "claude-code"
    public let displayName = "Claude Code"
    public let toolID: String

    public static let events = [
        "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
    ]

    public init(toolID: String = CLIPaths.keepAwakeToolID) {
        self.toolID = toolID
    }

    public func settingsURL(home: URL) -> URL {
        home.appendingPathComponent(".claude/settings.json")
    }

    public func isDetected(home: URL) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path)
    }

    public func status(cliPath: String, home: URL) -> AgentHookStatus {
        guard isDetected(home: home) else {
            return AgentHookStatus(agent: agent, displayName: displayName, state: .detectedAbsent)
        }
        let fileURL = settingsURL(home: home)
        let installed = HooksJSONMerger.isInstalled(
            events: Self.events, agent: agent, tool: toolID, cliPath: cliPath, fileURL: fileURL
        )
        if installed {
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .installed,
                detail: L10n.t("Restart Claude Code if it is already running.")
            )
        }
        if HooksJSONMerger.hasAnyHook(agent: agent, tool: toolID, fileURL: fileURL) {
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .notInstalled,
                detail: L10n.t("Hooks point to another Agent Helper location. Reinstall to update the command path.")
            )
        }
        return AgentHookStatus(agent: agent, displayName: displayName, state: .notInstalled)
    }

    public func install(cliPath: String, home: URL) throws {
        try HooksJSONMerger.install(
            events: Self.events,
            agent: agent,
            tool: toolID,
            cliPath: cliPath,
            fileURL: settingsURL(home: home)
        )
    }

    public func uninstall(home: URL) throws {
        try HooksJSONMerger.uninstall(
            events: Self.events, agent: agent, tool: toolID, fileURL: settingsURL(home: home)
        )
    }
}
