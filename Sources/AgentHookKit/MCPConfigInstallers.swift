import AppCore
import Foundation

/// Installs the `agenthelper mcp` server entry into an agent's MCP config so
/// the agent can call the `ask_human` tool. Currently implemented for pi
/// (`~/.pi/agent/mcp.json`); other agents can use the documented snippet.
public protocol AgentMCPInstaller: Sendable {
    var agent: String { get }
    var displayName: String { get }

    func isDetected(home: URL) -> Bool
    func status(cliPath: String, home: URL) -> AgentHookStatus
    func install(cliPath: String, home: URL) throws
    func uninstall(home: URL) throws
}

public extension AgentMCPInstaller {
    func status(cliPath: String) -> AgentHookStatus {
        status(cliPath: cliPath, home: FileManager.default.homeDirectoryForCurrentUser)
    }
    func install(cliPath: String) throws {
        try install(cliPath: cliPath, home: FileManager.default.homeDirectoryForCurrentUser)
    }
    func uninstall() throws {
        try uninstall(home: FileManager.default.homeDirectoryForCurrentUser)
    }
}

/// pi reads user-level MCP servers from `~/.pi/agent/mcp.json`. `exposure:
/// "direct"` declares the tool to the model without needing codemode or a
/// tool search, and `timeout: 1800` allows the human time to respond.
public struct PiMCPInstaller: AgentMCPInstaller {
    public static let serverName = "agenthelper"
    public let agent = "pi"
    public let displayName = "pi"

    public init() {}

    public func configURL(home: URL) -> URL {
        home.appendingPathComponent(".pi/agent/mcp.json")
    }

    public func isDetected(home: URL) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".pi/agent").path)
    }

    public func status(cliPath: String, home: URL) -> AgentHookStatus {
        guard isDetected(home: home) else {
            return AgentHookStatus(agent: agent, displayName: displayName, state: .detectedAbsent)
        }
        let url = configURL(home: home)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return AgentHookStatus(agent: agent, displayName: displayName, state: .notInstalled)
        }
        do {
            let root = try loadRoot(url)
            if let servers = root["mcpServers"], !(servers is [String: Any]) {
                throw HookInstallError.invalidJSON(url.path)
            }
            guard let servers = root["mcpServers"] as? [String: Any],
                  let entry = servers[Self.serverName] as? [String: Any] else {
                return AgentHookStatus(agent: agent, displayName: displayName, state: .notInstalled)
            }
            let command = entry["command"] as? String
            let args = entry["args"] as? [String]
            if command == cliPath, args == ["mcp"] {
                return AgentHookStatus(
                    agent: agent,
                    displayName: displayName,
                    state: .installed,
                    detail: L10n.t("Reload pi (/reload) or restart it to activate.")
                )
            }
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .notInstalled,
                detail: L10n.t("MCP config points to another Agent Helper location. Reinstall to update the command path."),
                needsAttention: true
            )
        } catch {
            return AgentHookStatus(
                agent: agent,
                displayName: displayName,
                state: .notInstalled,
                detail: L10n.format("Cannot parse %@. The file was left untouched.", url.path),
                needsAttention: true
            )
        }
    }

    public func install(cliPath: String, home: URL) throws {
        let url = configURL(home: home)
        var root = try loadRoot(url)
        if let servers = root["mcpServers"], !(servers is [String: Any]) {
            throw HookInstallError.invalidJSON(url.path)
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        if let existing = servers[Self.serverName], !(existing is [String: Any]) {
            throw HookInstallError.invalidJSON(url.path)
        }
        servers[Self.serverName] = [
            "command": cliPath,
            "args": ["mcp"],
            "description": "Human Help: ask the human to click, verify, or test something on screen with a floating guidance card.",
            "exposure": "direct",
            "timeout": 1800,
        ]
        root["mcpServers"] = servers
        try write(root: root, to: url)
    }

    public func uninstall(home: URL) throws {
        let url = configURL(home: home)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let original = try loadRoot(url)
        var root = original
        guard var servers = root["mcpServers"] as? [String: Any] else { return }
        servers.removeValue(forKey: Self.serverName)
        if servers.isEmpty {
            root.removeValue(forKey: "mcpServers")
        } else {
            root["mcpServers"] = servers
        }
        if root.isEmpty, original.isEmpty { return }
        try write(root: root, to: url)
    }

    // MARK: JSON helpers

    private func loadRoot(_ url: URL) throws -> [String: Any] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw HookInstallError.invalidJSON(url.path)
        }
        return root
    }

    private func write(root: [String: Any], to url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            var data = try JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            data.append(0x0A)
            try data.write(to: url, options: .atomic)
        } catch {
            throw HookInstallError.io(error.localizedDescription)
        }
    }
}

public struct AgentMCPInstallerRegistry: Sendable {
    public let installers: [any AgentMCPInstaller]

    public init(installers: [any AgentMCPInstaller]) {
        self.installers = installers
    }

    public static func standard() -> AgentMCPInstallerRegistry {
        AgentMCPInstallerRegistry(installers: [PiMCPInstaller()])
    }

    public func installer(for agent: String) -> (any AgentMCPInstaller)? {
        let normalized = AgentEventRules.normalizeAgent(agent)
        return installers.first { AgentEventRules.normalizeAgent($0.agent) == normalized }
    }

    public func statuses(
        cliPath: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AgentHookStatus] {
        installers.map { $0.status(cliPath: cliPath, home: home) }
    }
}
