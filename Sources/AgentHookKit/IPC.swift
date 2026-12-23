import AppCore
import Foundation

/// Line-delimited JSON (one request per connection) exchanged over the UNIX socket.
public struct IPCRequest: Codable, Sendable, Equatable {
    public var v: Int
    public var op: String
    /// Which tool the event is addressed to (`keep-awake`, …). Older CLIs omit
    /// it; the router treats a missing tool as `keep-awake`.
    public var tool: String?
    public var agent: String?
    public var event: String?
    public var session: String?
    public var pid: Int32?
    public var pidStart: UInt64?
    public var ts: Double?
    // Human-help IPC (`op == "human"`): action is request / status / cancel.
    public var action: String?
    public var requestID: String?
    public var humanRequest: HumanHelpRequest?

    public init(
        v: Int = 1,
        op: String = "event",
        tool: String? = nil,
        agent: String? = nil,
        event: String? = nil,
        session: String? = nil,
        pid: Int32? = nil,
        pidStart: UInt64? = nil,
        ts: Double? = nil,
        action: String? = nil,
        requestID: String? = nil,
        humanRequest: HumanHelpRequest? = nil
    ) {
        self.v = v
        self.op = op
        self.tool = tool
        self.agent = agent
        self.event = event
        self.session = session
        self.pid = pid
        self.pidStart = pidStart
        self.ts = ts
        self.action = action
        self.requestID = requestID
        self.humanRequest = humanRequest
    }

    public static func ping() -> IPCRequest {
        IPCRequest(op: "ping")
    }
}

public struct IPCResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var need: String?
    public var version: String?
    public var error: String?
    public var humanHelp: HumanHelpStatus?

    public init(
        ok: Bool,
        need: String? = nil,
        version: String? = nil,
        error: String? = nil,
        humanHelp: HumanHelpStatus? = nil
    ) {
        self.ok = ok
        self.need = need
        self.version = version
        self.error = error
        self.humanHelp = humanHelp
    }
}

public enum IPCCodec {
    /// Human-help requests carry instruction text and steps, so allow larger lines
    /// than the original 4 KB hook payload limit.
    public static let maxLineBytes = 128 * 1024

    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) -> T? {
        let trimmed = line.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: true).first ?? line
        return try? JSONDecoder().decode(type, from: Data(trimmed))
    }
}

public enum SocketPath {
    public static let envKey = "KEEPAWAKE_SOCKET"
    public static let appSupportSubdirectory = "AgentHelper"
    public static let socketFileName = "ipc.sock"

    /// Primary socket location shared by the app and the CLI. Both are
    /// unsandboxed, so `~/Library/Application Support/...` resolves identically.
    public static func defaultSocketURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment[envKey], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return homeDirectory
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(appSupportSubdirectory, isDirectory: true)
            .appendingPathComponent(socketFileName)
    }

    /// Where the CLI looks for the app's socket, in priority order. Includes the
    /// sandbox-container location so the CLI keeps working if the app is ever sandboxed.
    public static func candidateSocketURLs(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [URL] {
        if let override = environment[envKey], !override.isEmpty {
            return [URL(fileURLWithPath: override)]
        }
        var urls: [URL] = []
        urls.append(defaultSocketURL(homeDirectory: homeDirectory, environment: environment))
        let containers = homeDirectory.appendingPathComponent("Library/Containers", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil) {
            for entry in entries where entry.lastPathComponent.lowercased().contains("agenthelper")
                || entry.lastPathComponent.lowercased().contains("keepawake") {
                let sandboxed = entry
                    .appendingPathComponent("Data/Library/Application Support", isDirectory: true)
                    .appendingPathComponent(appSupportSubdirectory, isDirectory: true)
                    .appendingPathComponent(socketFileName)
                if !urls.contains(sandboxed) { urls.append(sandboxed) }
            }
        }
        return urls
    }
}
