import Foundation
import Testing
@testable import AgentHookKit

struct AgentEventRulesTests {
    @Test func codexMapping() {
        #expect(AgentEventRules.kind(agent: "codex", event: "UserPromptSubmit") == .begin)
        #expect(AgentEventRules.kind(agent: "codex", event: "PreToolUse") == .refresh)
        #expect(AgentEventRules.kind(agent: "codex", event: "PostToolUse") == .refresh)
        #expect(AgentEventRules.kind(agent: "codex", event: "PreModelRequest") == .refresh)
        #expect(AgentEventRules.kind(agent: "codex", event: "SubagentStop") == .refresh)
        #expect(AgentEventRules.kind(agent: "codex", event: "Stop") == .end)
        #expect(AgentEventRules.kind(agent: "codex", event: "Interrupt") == .end)
        #expect(AgentEventRules.kind(agent: "codex", event: "SessionEnd") == .end)
        #expect(AgentEventRules.kind(agent: "codex", event: "SessionStart") == .ignore)
        #expect(AgentEventRules.kind(agent: "codex", event: "SessionStart", keepAwakeOnSessionStart: true) == .begin)
        #expect(AgentEventRules.kind(agent: "codex", event: "PermissionRequest") == .ignore)
        #expect(AgentEventRules.kind(agent: "codex", event: "Unknown") == .ignore)
    }

    @Test func piMapping() {
        #expect(AgentEventRules.kind(agent: "pi", event: "agent_start") == .begin)
        #expect(AgentEventRules.kind(agent: "pi", event: "tool_execution_start") == .refresh)
        #expect(AgentEventRules.kind(agent: "pi", event: "tool_execution_end") == .refresh)
        #expect(AgentEventRules.kind(agent: "pi", event: "agent_settled") == .end)
        #expect(AgentEventRules.kind(agent: "pi", event: "session_shutdown") == .end)
        #expect(AgentEventRules.kind(agent: "pi", event: "agent_end") == .ignore)
        #expect(AgentEventRules.kind(agent: "pi", event: "SessionStart", keepAwakeOnSessionStart: true) == .ignore)
    }

    @Test func claudeAndOpenCodeMapping() {
        #expect(AgentEventRules.kind(agent: "claude-code", event: "UserPromptSubmit") == .begin)
        #expect(AgentEventRules.kind(agent: "claude", event: "PreToolUse") == .refresh)
        #expect(AgentEventRules.kind(agent: "claude-code", event: "Stop") == .end)
        #expect(AgentEventRules.kind(agent: "claude-code", event: "SubagentStop") == .ignore)
        #expect(AgentEventRules.kind(agent: "claude-code", event: "SessionStart", keepAwakeOnSessionStart: true) == .begin)

        #expect(AgentEventRules.kind(agent: "opencode", event: "session_busy") == .begin)
        #expect(AgentEventRules.kind(agent: "opencode", event: "session_idle") == .end)
        #expect(AgentEventRules.kind(agent: "opencode", event: "session_refresh") == .refresh)
        #expect(AgentEventRules.kind(agent: "opencode", event: "tool_execution_start") == .refresh)
        #expect(AgentEventRules.kind(agent: "opencode", event: "session.idle") == .ignore)
    }

    @Test func unknownAgentIsIgnored() {
        #expect(AgentEventRules.kind(agent: "mystery", event: "UserPromptSubmit") == .ignore)
    }

    @Test func normalizationAndHints() {
        #expect(AgentEventRules.normalizeAgent("Claude") == "claude-code")
        #expect(AgentEventRules.normalizeAgent("CODEX-CLI") == "codex")
        #expect(AgentEventRules.normalizeAgent("  pi ") == "  pi ")
        #expect(AgentEventRules.displayName(for: "codex") == "Codex")
        #expect(AgentEventRules.displayName(for: "claude") == "Claude Code")
        #expect(AgentEventRules.processHints(for: "codex") == ["codex"])
        #expect(AgentEventRules.processHints(for: "claude-code") == ["claude"])
        #expect(AgentEventRules.processHints(for: "unknown") == [])
        #expect(AgentEventRules.kind(agent: "codex", event: "Stop").need == "release")
        #expect(AgentEventRules.kind(agent: "codex", event: "UserPromptSubmit").need == "acquire")
    }
}

struct HookCommandTests {
    @Test func commandIsShellWrappedAndQuotesPaths() {
        let plain = HooksJSONMerger.command(
            cliPath: "/Applications/AgentHelper.app/Contents/MacOS/agenthelper",
            tool: "keep-awake", agent: "codex", event: "Stop"
        )
        #expect(plain == "/bin/sh -c '/Applications/AgentHelper.app/Contents/MacOS/agenthelper hook --tool keep-awake --agent codex --event Stop'")
        #expect(plain.contains("agenthelper hook --tool keep-awake"))

        let withSpace = HooksJSONMerger.command(
            cliPath: "/Applications/Agent Helper.app/Contents/MacOS/agenthelper",
            tool: "keep-awake", agent: "pi", event: "UserPromptSubmit"
        )
        #expect(withSpace == "/bin/sh -c '/Applications/Agent Helper.app/Contents/MacOS/agenthelper hook --tool keep-awake --agent pi --event UserPromptSubmit'")

        let withQuote = HooksJSONMerger.command(
            cliPath: "/tmp/Bob's app/agenthelper", tool: "keep-awake", agent: "codex", event: "Stop"
        )
        #expect(withQuote.hasPrefix("/bin/sh -c "))
        #expect(!withQuote.contains("'/tmp/Bob's"))
        #expect(withQuote.contains("'\\''"))
    }

    @Test func recognizesOwnAndLegacyCommands() {
        let ours = HooksJSONMerger.command(cliPath: "/x/agenthelper", tool: "keep-awake", agent: "codex", event: "Stop")
        #expect(HooksJSONMerger.isOurCommand(ours, agent: "codex", tool: "keep-awake"))
        #expect(!HooksJSONMerger.isOurCommand(ours, agent: "pi", tool: "keep-awake"))
        #expect(!HooksJSONMerger.isOurCommand(ours, agent: "codex", tool: "other-tool"))
        #expect(!HooksJSONMerger.isOurCommand("/bin/sh -c 'rex __internal session-start'", agent: "codex", tool: "keep-awake"))
        #expect(!HooksJSONMerger.isOurCommand(nil, agent: "codex", tool: "keep-awake"))

        // Legacy KeepAwake ≤ 1.x command: recognized for keep-awake only.
        let legacy = "/bin/sh -c '/Applications/KeepAwake.app/Contents/MacOS/keepawake hook --agent codex --event Stop'"
        #expect(HooksJSONMerger.isOurCommand(legacy, agent: "codex", tool: "keep-awake"))
        #expect(!HooksJSONMerger.isOurCommand(legacy, agent: "codex", tool: "other-tool"))
    }
}

struct SocketPathAndCodecTests {
    @Test func codecRoundTrip() throws {
        let request = IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "s-1", pid: 1234, pidStart: 99, ts: 1.5)
        let line = try IPCCodec.encodeLine(request)
        #expect(line.last == 0x0A)
        #expect(!line.dropLast().contains(0x0A))
        let decoded = IPCCodec.decode(IPCRequest.self, from: line)
        #expect(decoded == request)

        let response = IPCResponse(ok: true, need: "acquire", version: "1.0.0")
        let responseLine = try IPCCodec.encodeLine(response)
        #expect(IPCCodec.decode(IPCResponse.self, from: responseLine) == response)
        #expect(IPCCodec.decode(IPCRequest.self, from: Data("not json".utf8)) == nil)
    }

    @Test func socketPathResolution() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let url = SocketPath.defaultSocketURL(homeDirectory: home, environment: [:])
        #expect(url.path == "/Users/tester/Library/Application Support/AgentHelper/ipc.sock")

        let override = SocketPath.defaultSocketURL(homeDirectory: home, environment: [SocketPath.envKey: "/tmp/custom.sock"])
        #expect(override.path == "/tmp/custom.sock")
        #expect(SocketPath.candidateSocketURLs(homeDirectory: home, environment: [SocketPath.envKey: "/tmp/custom.sock"]).map(\.path) == ["/tmp/custom.sock"])
        #expect(SocketPath.candidateSocketURLs(homeDirectory: home, environment: [:]).first?.path == url.path)
    }
}

struct InstallerTests {
    private func makeHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeepAwakeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func readJSON(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func commands(in root: [String: Any], event: String) -> [String] {
        guard let hooks = root["hooks"] as? [String: Any],
              let groups = hooks[event] as? [[String: Any]] else { return [] }
        return groups.flatMap { group in
            (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        }
    }

    // MARK: Codex

    @Test func codexInstallMergesPreservesAndIsIdempotent() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")
        let original: [String: Any] = [
            "custom": ["keep": true],
            "hooks": [
                "SessionStart": [[
                    "hooks": [[
                        "type": "command",
                        "command": "/bin/sh -c 'rex __internal session-start --agent codex'",
                        "timeout": 5,
                    ]],
                ]],
            ],
        ]
        let originalData = try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted, .sortedKeys])
        try originalData.write(to: hooksURL)

        let installer = CodexHooksInstaller()
        #expect(installer.isDetected(home: home))
        #expect(installer.status(cliPath: "/fake/keepawake", home: home).state == .notInstalled)

        try installer.install(cliPath: "/fake/keepawake", home: home)
        let status = installer.status(cliPath: "/fake/keepawake", home: home)
        #expect(status.state == .installed)
        #expect(status.needsAttention)

        let backup = URL(fileURLWithPath: hooksURL.path + ".keepawake-backup")
        #expect(try Data(contentsOf: backup) == originalData)

        var root = try readJSON(hooksURL)
        #expect(root["custom"] as? [String: Bool] == ["keep": true])
        #expect(commands(in: root, event: "SessionStart") == ["/bin/sh -c 'rex __internal session-start --agent codex'"])
        for event in CodexHooksInstaller.events {
            let cmds = commands(in: root, event: event)
            #expect(cmds.count == 1, "event \(event)")
            #expect(cmds.first?.contains("/fake/keepawake hook --tool keep-awake --agent codex --event \(event)") == true)
        }

        // Idempotent reinstall
        try installer.install(cliPath: "/fake/keepawake", home: home)
        root = try readJSON(hooksURL)
        for event in CodexHooksInstaller.events {
            #expect(commands(in: root, event: event).count == 1, "event \(event) duplicated")
        }

        // Uninstall restores the user content, leaving rex and custom keys intact
        try installer.uninstall(home: home)
        root = try readJSON(hooksURL)
        #expect(root["custom"] as? [String: Bool] == ["keep": true])
        #expect(commands(in: root, event: "SessionStart") == ["/bin/sh -c 'rex __internal session-start --agent codex'"])
        for event in CodexHooksInstaller.events {
            #expect(commands(in: root, event: event).isEmpty)
            #expect(root["hooks"] != nil)
        }
        #expect(installer.status(cliPath: "/fake/keepawake", home: home).state == .notInstalled)
    }

    @Test func codexUninstallDeletesFileItCreated() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")

        let installer = CodexHooksInstaller()
        try installer.install(cliPath: "/fake/keepawake", home: home)
        #expect(FileManager.default.fileExists(atPath: hooksURL.path))
        try installer.uninstall(home: home)
        #expect(!FileManager.default.fileExists(atPath: hooksURL.path))
        #expect(!FileManager.default.fileExists(atPath: hooksURL.path + ".keepawake-backup"))
    }

    @Test func codexInvalidJSONIsLeftUntouched() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")
        let garbage = Data("{ not valid json".utf8)
        try garbage.write(to: hooksURL)

        let installer = CodexHooksInstaller()
        #expect(throws: HookInstallError.invalidJSON(hooksURL.path)) {
            try installer.install(cliPath: "/fake/keepawake", home: home)
        }
        #expect(try Data(contentsOf: hooksURL) == garbage)
    }

    @Test func codexDetectedAbsent() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = CodexHooksInstaller()
        #expect(!installer.isDetected(home: home))
        #expect(installer.status(cliPath: "/fake/keepawake", home: home).state == .detectedAbsent)
    }

    // MARK: pi

    @Test func piInstallUninstallRoundTrip() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let piDir = home.appendingPathComponent(".pi/agent")
        try FileManager.default.createDirectory(at: piDir, withIntermediateDirectories: true)

        let installer = PiExtensionInstaller()
        #expect(installer.status(cliPath: "/fake path/keepawake", home: home).state == .notInstalled)

        try installer.install(cliPath: "/fake path/keepawake", home: home)
        let url = installer.extensionURL(home: home)
        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.contains("Managed by Agent Helper"))
        #expect(content.contains("\"/fake path/keepawake\""))
        #expect(content.contains("const TOOL = \"keep-awake\";"))
        #expect(content.contains("\"--tool\", TOOL"))
        #expect(url.lastPathComponent == "agenthelper.ts")
        #expect(content.contains("agent_start"))
        #expect(content.contains("agent_settled"))
        #expect(content.contains("session_shutdown"))
        #expect(content.contains("tool_execution_start"))
        #expect(content.contains("tool_execution_end"))
        #expect(!content.contains("agent_end"))
        #expect(installer.status(cliPath: "/fake path/keepawake", home: home).state == .installed)
        #expect(installer.status(cliPath: "/other/keepawake", home: home).state == .notInstalled)

        // Reinstall overwrites with the new CLI path
        try installer.install(cliPath: "/other/keepawake", home: home)
        #expect(installer.status(cliPath: "/other/keepawake", home: home).state == .installed)

        try installer.uninstall(home: home)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(installer.status(cliPath: "/other/keepawake", home: home).state == .notInstalled)

        // Installing removes the legacy KeepAwake ≤ 1.x extension file.
        let legacy = installer.extensionsDirectory(home: home).appendingPathComponent("keepawake.ts")
        try "// old".write(to: legacy, atomically: true, encoding: .utf8)
        try installer.install(cliPath: "/other/keepawake", home: home)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func piDetectedAbsent() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(PiExtensionInstaller().status(cliPath: "/fake/keepawake", home: home).state == .detectedAbsent)
    }

    // MARK: Claude Code

    @Test func claudeInstallRespectsExistingSettings() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let claudeDir = home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let settingsURL = claudeDir.appendingPathComponent("settings.json")
        let original: [String: Any] = [
            "permissions": ["allow": ["Bash(ls:*)"], "deny": []],
            "hooks": [
                "Stop": [[
                    "hooks": [[
                        "type": "command",
                        "command": "/usr/local/bin/other-hook",
                        "timeout": 10,
                    ]],
                ]],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsURL)

        let installer = ClaudeHooksInstaller()
        #expect(installer.status(cliPath: "/fake/keepawake", home: home).state == .notInstalled)

        try installer.install(cliPath: "/fake/keepawake", home: home)
        #expect(installer.status(cliPath: "/fake/keepawake", home: home).state == .installed)
        var root = try readJSON(settingsURL)
        #expect(root["permissions"] != nil)
        #expect(commands(in: root, event: "Stop").contains("/usr/local/bin/other-hook"))
        #expect(commands(in: root, event: "Stop").contains { $0.contains("--agent claude-code") })

        try installer.uninstall(home: home)
        root = try readJSON(settingsURL)
        #expect(root["permissions"] != nil)
        #expect(commands(in: root, event: "Stop") == ["/usr/local/bin/other-hook"])
        for event in ClaudeHooksInstaller.events where event != "Stop" {
            #expect(commands(in: root, event: event).isEmpty)
        }
    }

    @Test func claudeDetectedAbsent() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(ClaudeHooksInstaller().status(cliPath: "/fake/keepawake", home: home).state == .detectedAbsent)
    }

    @Test func openCodeInstallUninstallRoundTrip() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let openCode = OpenCodePluginInstaller()
        #expect(openCode.status(cliPath: "/fake path/keepawake", home: home).state == .detectedAbsent)

        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config/opencode"), withIntermediateDirectories: true)
        #expect(openCode.status(cliPath: "/fake path/keepawake", home: home).state == .notInstalled)

        try openCode.install(cliPath: "/fake path/keepawake", home: home)
        let url = openCode.pluginURL(home: home)
        #expect(url.path.hasSuffix("/.config/opencode/plugins/agenthelper.ts"))
        let content = try String(contentsOf: url, encoding: .utf8)
        #expect(content.contains("Managed by Agent Helper"))
        #expect(content.contains("import { Plugin } from \"@opencode/plugin\";"))
        #expect(content.contains("const CLI = \"/fake path/keepawake\";"))
        #expect(content.contains("const TOOL = \"keep-awake\";"))
        #expect(content.contains("\"--tool\", TOOL"))
        #expect(content.contains("id: \"agenthelper\""))
        #expect(content.contains("ctx.event.subscribe"))
        #expect(content.contains("session.execution.started"))
        #expect(content.contains("session.execution.succeeded"))
        #expect(content.contains("session.execution.failed"))
        #expect(content.contains("session.execution.interrupted"))
        #expect(content.contains("session.step.started"))
        #expect(content.contains("session.tool.called"))
        #expect(content.contains("session.retry.scheduled"))
        #expect(content.contains("session_busy"))
        #expect(content.contains("session_refresh"))
        #expect(content.contains("session_idle"))
        #expect(content.contains("firstDelivery"))
        #expect(openCode.status(cliPath: "/fake path/keepawake", home: home).state == .installed)
        #expect(openCode.status(cliPath: "/other/keepawake", home: home).state == .notInstalled)

        try openCode.install(cliPath: "/other/keepawake", home: home)
        #expect(openCode.status(cliPath: "/other/keepawake", home: home).state == .installed)

        try openCode.uninstall(home: home)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(openCode.status(cliPath: "/other/keepawake", home: home).state == .notInstalled)

        // Installing removes the legacy KeepAwake ≤ 1.x plugin file.
        let legacy = openCode.pluginsDirectory(home: home).appendingPathComponent("keepawake.ts")
        try "// old".write(to: legacy, atomically: true, encoding: .utf8)
        try openCode.install(cliPath: "/other/keepawake", home: home)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func registryStandardOrderAndLookup() {
        let registry = HookInstallerRegistry.standard()
        #expect(registry.installers.map(\.agent) == ["codex", "pi", "opencode", "claude-code"])
        #expect(registry.installer(for: "claude")?.agent == "claude-code")
        #expect(registry.installer(for: "unknown") == nil)
    }
}

struct ProcessProbeTests {
    @Test func ownProcessIsAlive() {
        let pid = getpid()
        #expect(ProcessProbe.name(of: pid) != nil)
        let start = ProcessProbe.startTime(of: pid)
        #expect(start != nil)
        #expect(ProcessProbe.isAlive(pid: pid, startTime: start))
        #expect(!ProcessProbe.isAlive(pid: pid, startTime: (start ?? 0) &+ 1))
        #expect(ProcessProbe.info(for: pid)?.parentPID == getppid())
    }

    @Test func deadPidIsNotAlive() {
        #expect(!ProcessProbe.isAlive(pid: 2_000_000, startTime: nil))
        #expect(ProcessProbe.startTime(of: 2_000_000) == nil)
        #expect(ProcessProbe.info(for: 0) == nil)
    }

    @Test func findAncestorMatchesOwnName() throws {
        let pid = getpid()
        let ownName = try #require(ProcessProbe.name(of: pid))
        #expect(ProcessProbe.findAncestor(matching: [ownName.lowercased()], startingAt: pid) == pid)
        #expect(ProcessProbe.findAncestor(matching: [], startingAt: pid) == nil)
        #expect(ProcessProbe.findAncestor(matching: ["definitely-not-a-real-process-name"], startingAt: pid) == nil)
    }
}

/// Serves exactly one connection on a background queue to exercise HookClient.
private final class OneShotServer: @unchecked Sendable {
    let path: String
    private let ready = DispatchSemaphore(value: 0)

    init() {
        path = "/tmp/ka-hooktest-\(UUID().uuidString.prefix(8)).sock"
    }

    func startAndRun() {
        let path = self.path
        DispatchQueue.global().async {
            guard let address = UnixSocketAddress(path: path) else { return }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return }
            defer { close(fd) }
            guard address.withSockaddr({ bind(fd, $0, $1) }) == 0 else { return }
            defer { unlink(path) }
            guard listen(fd, 4) == 0 else { return }
            self.ready.signal()
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            _ = SocketIO.readLine(fd: client, timeoutMs: 2000, maxBytes: IPCCodec.maxLineBytes)
            if let data = try? IPCCodec.encodeLine(IPCResponse(ok: true, need: "acquire", version: "test")) {
                _ = SocketIO.writeAll(fd: client, data: data)
            }
        }
    }

    func waitUntilReady() {
        ready.wait()
    }
}

struct HookClientTests {
    @Test func sendReceivesResponse() {
        let server = OneShotServer()
        server.startAndRun()
        server.waitUntilReady()

        let request = IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 42)
        let result = HookClient.send(request, to: [URL(fileURLWithPath: server.path)], timeoutMs: 2000)
        #expect(result.error == nil)
        #expect(result.response?.ok == true)
        #expect(result.response?.need == "acquire")
        #expect(result.connectedPath == server.path)
    }

    @Test func sendFailsFastWhenNothingIsListening() {
        let url = URL(fileURLWithPath: "/tmp/ka-missing-\(UUID().uuidString.prefix(8)).sock")
        let started = Date()
        let result = HookClient.send(IPCRequest.ping(), to: [url], timeoutMs: 100)
        #expect(result.response == nil)
        #expect(result.error != nil)
        #expect(Date().timeIntervalSince(started) < 2)
    }
}

struct HookInstallerReviewTests {
    private func makeHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("KeepAwakeReview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func readJSON(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func commands(in root: [String: Any], event: String) -> [String] {
        guard let hooks = root["hooks"] as? [String: Any],
              let groups = hooks[event] as? [[String: Any]] else { return [] }
        return groups.flatMap { group in
            (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        }
    }

    @Test func codexStaleCliPathIsReportedAndFixedByReinstall() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)

        let installer = CodexHooksInstaller()
        try installer.install(cliPath: "/old/KeepAwake.app/Contents/MacOS/keepawake", home: home)
        #expect(installer.status(cliPath: "/old/KeepAwake.app/Contents/MacOS/keepawake", home: home).state == .installed)

        let stale = installer.status(cliPath: "/new/KeepAwake.app/Contents/MacOS/keepawake", home: home)
        #expect(stale.state == .notInstalled)
        #expect(stale.detail != nil)

        try installer.install(cliPath: "/new/KeepAwake.app/Contents/MacOS/keepawake", home: home)
        #expect(installer.status(cliPath: "/new/KeepAwake.app/Contents/MacOS/keepawake", home: home).state == .installed)
        let root = try readJSON(home.appendingPathComponent(".codex/hooks.json"))
        for event in CodexHooksInstaller.events {
            let cmds = commands(in: root, event: event)
            #expect(cmds.count == 1)
            #expect(cmds.first?.contains("/new/KeepAwake.app/Contents/MacOS/keepawake") == true)
            #expect(cmds.first?.contains("/old/") == false)
        }
    }

    @Test func installRejectsUnexpectedHookShapesWithoutClobbering() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")
        let installer = CodexHooksInstaller()

        // Shape 1: "hooks" is not an object.
        let badHooks = Data(#"{"hooks": "oops"}"#.utf8)
        try badHooks.write(to: hooksURL)
        #expect(throws: HookInstallError.invalidJSON(hooksURL.path)) {
            try installer.install(cliPath: "/fake/keepawake", home: home)
        }
        #expect(try Data(contentsOf: hooksURL) == badHooks)

        // Shape 2: an event's value is not an array of groups.
        let badEvent = Data(#"{"hooks": {"Stop": "oops"}}"#.utf8)
        try badEvent.write(to: hooksURL)
        #expect(throws: HookInstallError.invalidJSON(hooksURL.path)) {
            try installer.install(cliPath: "/fake/keepawake", home: home)
        }
        #expect(try Data(contentsOf: hooksURL) == badEvent)
    }

    @Test func generatedHookEntryIsMinimal() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let installer = CodexHooksInstaller()
        try installer.install(cliPath: "/fake/keepawake", home: home)

        let root = try readJSON(home.appendingPathComponent(".codex/hooks.json"))
        let hooks = try #require(root["hooks"] as? [String: Any])
        let groups = try #require(hooks["UserPromptSubmit"] as? [[String: Any]])
        let entry = try #require((groups.first?["hooks"] as? [[String: Any]])?.first)
        #expect(entry["type"] as? String == "command")
        #expect(entry["timeout"] as? Int == 3)
        #expect(entry["statusMessage"] == nil, "no per-tool-call status flicker in the agent UI")
    }

    @Test func backupKeepsOriginalFilePermissions() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")
        try Data("{}".utf8).write(to: hooksURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hooksURL.path)

        try CodexHooksInstaller().install(cliPath: "/fake/keepawake", home: home)
        let backup = hooksURL.path + ".keepawake-backup"
        let attrs = try FileManager.default.attributesOfItem(atPath: backup)
        let perms = try #require(attrs[.posixPermissions] as? NSNumber)
        #expect(perms.intValue == 0o600)
    }
}


struct LegacyHookMigrationTests {
    private func makeHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AgentHelperMigration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func codexReplacesLegacyKeepAwakeHooks() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let codexDir = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")
        let legacy: [String: Any] = [
            "hooks": [
                "UserPromptSubmit": [[
                    "hooks": [[
                        "type": "command",
                        "command": "/bin/sh -c '/old/KeepAwake.app/Contents/MacOS/keepawake hook --agent codex --event UserPromptSubmit'",
                        "timeout": 3,
                    ]],
                ]],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacy, options: [.prettyPrinted]).write(to: hooksURL)

        let installer = CodexHooksInstaller()
        try installer.install(cliPath: "/new/AgentHelper.app/Contents/MacOS/agenthelper", home: home)

        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: hooksURL)) as? [String: Any])
        let hooks = try #require(root["hooks"] as? [String: Any])
        let groups = try #require(hooks["UserPromptSubmit"] as? [[String: Any]])
        let cmds = groups.flatMap { group in
            (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        }
        #expect(cmds.count == 1)
        #expect(cmds[0].contains("/new/AgentHelper.app/Contents/MacOS/agenthelper hook --tool keep-awake --agent codex --event UserPromptSubmit"))
        #expect(!cmds[0].contains("/old/KeepAwake.app"))
        #expect(installer.status(cliPath: "/new/AgentHelper.app/Contents/MacOS/agenthelper", home: home).state == .installed)

        // A different CLI path is reported as stale.
        let stale = installer.status(cliPath: "/elsewhere/agenthelper", home: home)
        #expect(stale.state == .notInstalled)
        #expect(stale.detail != nil)
    }
}
