import AppCore
import Foundation

public enum HookInstallError: Error, LocalizedError, Equatable {
    case invalidJSON(String)
    case unsupportedAgent(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let path):
            return L10n.format("Cannot parse %@. The file was left untouched.", path)
        case .unsupportedAgent(let agent):
            return L10n.format("%@ integration is not available yet.", agent)
        case .io(let message):
            return message
        }
    }
}

public struct AgentHookStatus: Equatable, Sendable {
    public enum State: String, Sendable {
        case installed
        case notInstalled
        case detectedAbsent
        case unsupported
    }

    public var agent: String
    public var displayName: String
    public var state: State
    public var detail: String?
    public var needsAttention: Bool

    public init(
        agent: String,
        displayName: String,
        state: State,
        detail: String? = nil,
        needsAttention: Bool = false
    ) {
        self.agent = agent
        self.displayName = displayName
        self.state = state
        self.detail = detail
        self.needsAttention = needsAttention
    }
}

public protocol HookInstaller: Sendable {
    var agent: String { get }
    var displayName: String { get }

    func isDetected(home: URL) -> Bool
    func status(cliPath: String, home: URL) -> AgentHookStatus
    func install(cliPath: String, home: URL) throws
    func uninstall(home: URL) throws
}

public extension HookInstaller {
    func isDetected() -> Bool {
        isDetected(home: FileManager.default.homeDirectoryForCurrentUser)
    }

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

/// Order here is the display order in Settings → AI Agent.
public struct HookInstallerRegistry: Sendable {
    public let installers: [any HookInstaller]

    public init(installers: [any HookInstaller]) {
        self.installers = installers
    }

    public static func standard() -> HookInstallerRegistry {
        HookInstallerRegistry(installers: [
            CodexHooksInstaller(),
            PiExtensionInstaller(),
            OpenCodePluginInstaller(),
            ClaudeHooksInstaller(),
        ])
    }

    public func installer(for agent: String) -> (any HookInstaller)? {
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
