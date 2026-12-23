import AgentHookKit
import AppCore
import Darwin
import Foundation

enum CLI {
    static func run(_ rawArgs: [String]) -> Int32 {
        var args = rawArgs
        guard let command = args.first else {
            printUsage()
            return 0
        }
        args.removeFirst()
        switch command {
        case "hook":
            return runHook(args)
        case "hooks":
            return runHooks(args)
        case "ping":
            return runPing()
        case "main", "show":
            return openURL("agenthelper://main")
        case "settings":
            return openURL("agenthelper://settings")
        case "menubar":
            return runMenubar(args)
        case "floating":
            return runFloating(args)
        case "human":
            return runHuman(args)
        case "mcp":
            return runMCP(args)
        case "doctor":
            return runDoctor()
        case "version", "--version", "-v":
            print("agenthelper \(AppInfo.version) (Agent Helper)")
            return 0
        case "help", "--help", "-h":
            printUsage()
            return 0
        default:
            FileHandle.standardError.write(Data("Unknown command: \(command)\n".utf8))
            printUsage()
            return 2
        }
    }

    // MARK: - hook

    private static func runHook(_ args: [String]) -> Int32 {
        let flags = parseFlags(args)
        guard let rawAgent = flags["agent"], let event = flags["event"], !rawAgent.isEmpty, !event.isEmpty else {
            debugLog("hook: missing --agent or --event")
            return 0
        }
        let agent = AgentEventRules.normalizeAgent(rawAgent)
        let tool = (flags["tool"].flatMap { $0.isEmpty ? nil : $0 }) ?? CLIPaths.keepAwakeToolID

        var session = flags["session"]
        if session == nil || session?.isEmpty == true {
            let json = readStdinJSON(timeoutMs: 50)
            session = extractSessionID(from: json)
        }
        if let value = session {
            session = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
            if session?.isEmpty == true { session = nil }
        }

        var pid: Int32?
        if let pidString = flags["pid"], let value = Int32(pidString) {
            pid = value
        } else {
            let hints = AgentEventRules.processHints(for: agent)
            if !hints.isEmpty,
               let found = ProcessProbe.findAncestor(matching: hints, startingAt: getppid()) {
                pid = found
            }
        }
        var pidStart: UInt64?
        if let pidStartString = flags["pid-start"], let value = UInt64(pidStartString) {
            pidStart = value
        } else if let pid {
            pidStart = ProcessProbe.startTime(of: pid)
        }

        let request = IPCRequest(
            op: "event",
            tool: tool,
            agent: agent,
            event: event,
            session: session,
            pid: pid,
            pidStart: pidStart,
            ts: Date().timeIntervalSince1970
        )

        let candidates = SocketPath.candidateSocketURLs()
        var result = HookClient.send(request, to: candidates, timeoutMs: 250)

        // If the app is not running, try to launch it for begin-ish events only.
        // Other tools cannot be classified here yet, so any of their events may
        // trigger a (rate-limited) background launch.
        let isBeginish: Bool
        if tool == CLIPaths.keepAwakeToolID {
            let kind = AgentEventRules.kind(agent: agent, event: event)
            isBeginish = kind == .begin || event == "SessionStart"
        } else {
            isBeginish = true
        }
        if result.response == nil, result.connectedPath == nil, isBeginish, AppLauncher.launchIfPossible() {
            result = HookClient.send(request, to: candidates, timeoutMs: 250)
        }

        if let response = result.response {
            debugLog("hook: tool=\(tool) \(agent) \(event) session=\(session ?? "-") pid=\(pid.map(String.init) ?? "-") need=\(response.need ?? "-")")
        } else {
            debugLog("hook: tool=\(tool) \(agent) \(event) not delivered (\(result.error ?? "unknown"))")
        }
        // Never fail the agent.
        return 0
    }

    // MARK: - hooks

    private static func runHooks(_ args: [String]) -> Int32 {
        guard let sub = args.first else {
            printHooksUsage()
            return 2
        }
        let flags = parseFlags(Array(args.dropFirst()))
        let registry = HookInstallerRegistry.standard()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cliPath = CLIPaths.currentCLIPath()

        switch sub {
        case "status":
            let statuses = registry.statuses(cliPath: cliPath, home: home)
            if flags["json"] != nil {
                let payload: [[String: Any]] = statuses.map { status in
                    var item: [String: Any] = [
                        "agent": status.agent,
                        "displayName": status.displayName,
                        "state": status.state.rawValue,
                        "needsAttention": status.needsAttention,
                    ]
                    if let detail = status.detail { item["detail"] = detail }
                    return item
                }
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                   let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            } else {
                for status in statuses {
                    var line = "\(status.agent): \(status.state.rawValue)"
                    if let detail = status.detail { line += " — \(detail)" }
                    print(line)
                }
            }
            return 0

        case "install", "uninstall":
            let isInstall = sub == "install"
            let targets = resolveTargets(flags: flags, registry: registry)
            guard !targets.isEmpty else {
                FileHandle.standardError.write(Data("Specify --agent <name> or --all.\n".utf8))
                return 2
            }
            var failures = 0
            for installer in targets {
                let status = installer.status(cliPath: cliPath, home: home)
                if status.state == .detectedAbsent {
                    print("\(installer.agent): skipped (not detected)")
                    continue
                }
                if status.state == .unsupported {
                    print("\(installer.agent): skipped (not available yet)")
                    continue
                }
                do {
                    if isInstall {
                        try installer.install(cliPath: cliPath, home: home)
                        print("\(installer.agent): installed")
                        if installer is CodexHooksInstaller {
                            print("  Open Codex once and choose Trust if it asks to review hooks.")
                        }
                    } else {
                        try installer.uninstall(home: home)
                        print("\(installer.agent): uninstalled")
                    }
                } catch {
                    failures += 1
                    FileHandle.standardError.write(Data("\(installer.agent): failed — \(error.localizedDescription)\n".utf8))
                }
            }
            return failures == 0 ? 0 : 1

        default:
            printHooksUsage()
            return 2
        }
    }

    private static func resolveTargets(flags: [String: String], registry: HookInstallerRegistry) -> [any HookInstaller] {
        if flags["all"] != nil {
            return registry.installers
        }
        if let agent = flags["agent"], let installer = registry.installer(for: agent) {
            return [installer]
        }
        return []
    }

    // MARK: - ping / doctor

    private static func runPing() -> Int32 {
        let request = IPCRequest.ping()
        let result = HookClient.send(request, to: SocketPath.candidateSocketURLs(), timeoutMs: 500)
        if let response = result.response {
            if let data = try? JSONEncoder().encode(response), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return response.ok ? 0 : 1
        }
        FileHandle.standardError.write(Data("Agent Helper app is not reachable: \(result.error ?? "unknown")\n".utf8))
        return 1
    }

    private static func runDoctor() -> Int32 {
        let registry = HookInstallerRegistry.standard()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cliPath = CLIPaths.currentCLIPath()
        print("agenthelper \(AppInfo.version) (Agent Helper)")
        print("cli: \(cliPath)")
        print("socket candidates:")
        for url in SocketPath.candidateSocketURLs() {
            print("  \(url.path)\(FileManager.default.fileExists(atPath: url.path) ? " (present)" : "")")
        }
        let ping = HookClient.send(IPCRequest.ping(), to: SocketPath.candidateSocketURLs(), timeoutMs: 500)
        if let response = ping.response, response.ok {
            print("app: reachable (version \(response.version ?? "unknown")) at \(ping.connectedPath ?? "?")")
        } else {
            print("app: not reachable (\(ping.error ?? "unknown"))")
        }
        print("integrations:")
        for status in registry.statuses(cliPath: cliPath, home: home) {
            var line = "  \(status.agent): \(status.state.rawValue)"
            if let detail = status.detail { line += " — \(detail)" }
            print(line)
        }
        print("mcp:")
        for status in AgentMCPInstallerRegistry.standard().statuses(cliPath: cliPath, home: home) {
            var line = "  \(status.agent): \(status.state.rawValue)"
            if let detail = status.detail { line += " — \(detail)" }
            print(line)
        }
        return 0
    }

    // MARK: - settings / menubar

    private static func openURL(_ string: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", string]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? 0 : 1
        } catch {
            return 1
        }
    }

    private static func runMenubar(_ args: [String]) -> Int32 {
        let action = (args.first ?? "status").lowercased()
        switch action {
        case "show", "on":
            return openURL("agenthelper://icon?show=1")
        case "hide", "off":
            return openURL("agenthelper://icon?show=0")
        case "status":
            let hidden = readBoolDefault(key: SettingsStore.Keys.hideMenuBarIcon) ?? false
            print(hidden ? "hidden" : "visible")
            return 0
        default:
            FileHandle.standardError.write(Data("Usage: agenthelper menubar show|hide|status\n".utf8))
            return 2
        }
    }

    /// Reads a preference from the app's defaults domain via `/usr/bin/defaults`.
    /// (Using `UserDefaults(suiteName: bundleID)` from inside the same app bundle
    /// is rejected by Foundation, and `.standard` would depend on how the CLI
    /// was launched.)
    private static func readBoolDefault(key: String) -> Bool? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", AppInfo.bundleIdentifier, key]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if ["1", "true", "yes"].contains(text) { return true }
        if ["0", "false", "no"].contains(text) { return false }
        return nil
    }

    // MARK: - human

    private static func runHuman(_ args: [String]) -> Int32 {
        guard let sub = args.first else {
            printHumanUsage()
            return 2
        }
        let flags = parseFlags(Array(args.dropFirst()))
        switch sub {
        case "ask":
            guard let message = flags["message"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !message.isEmpty else {
                FileHandle.standardError.write(Data("human ask: --message is required\n".utf8))
                printHumanUsage()
                return 2
            }
            var steps: [String] = []
            if let rawSteps = flags["steps"] {
                steps = rawSteps
                    .split(whereSeparator: { $0 == ";" || $0 == "\n" })
                    .map { String($0) }
            }
            var anchor: HumanHelpAnchor?
            if flags["x"] != nil || flags["y"] != nil {
                guard let xString = flags["x"], let yString = flags["y"],
                      let x = Double(xString), let y = Double(yString) else {
                    FileHandle.standardError.write(Data("human ask: --x and --y must both be numbers\n".utf8))
                    return 2
                }
                let width = flags["width"].flatMap(Double.init)
                let height = flags["height"].flatMap(Double.init)
                anchor = HumanHelpAnchor(x: x, y: y, width: width, height: height)
            }
            let timeout = flags["timeout"].flatMap(Double.init)
            let request = HumanHelpRequest(
                title: flags["title"],
                message: message,
                steps: steps,
                anchor: anchor,
                timeout: timeout,
                agent: flags["agent"] ?? "cli"
            )
            let result = HumanHelpClient.ask(request, launchIfNeeded: true)
            return printHumanResult(result)

        case "status":
            guard let id = flags["id"], !id.isEmpty else {
                FileHandle.standardError.write(Data("human status: --id is required\n".utf8))
                return 2
            }
            return printHumanResult(HumanHelpClient.status(id: id))

        case "cancel":
            guard let id = flags["id"], !id.isEmpty else {
                FileHandle.standardError.write(Data("human cancel: --id is required\n".utf8))
                return 2
            }
            return printHumanResult(HumanHelpClient.cancel(id: id))

        default:
            printHumanUsage()
            return 2
        }
    }

    private static func printHumanResult(_ result: HumanHelpClient.Result) -> Int32 {
        if let status = result.status {
            var payload: [String: Any] = [
                "id": status.id,
                "state": status.state.rawValue,
            ]
            if let note = status.note, !note.isEmpty {
                payload["note"] = note
            }
            if let data = try? JSONSerialization.data(
                withJSONObject: payload,
                options: [.sortedKeys, .withoutEscapingSlashes]
            ), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return 0
        }
        let message = result.error ?? "unknown error"
        FileHandle.standardError.write(Data("human: \(message)\n".utf8))
        return 1
    }

    private static func printHumanUsage() {
        print("""
        USAGE
          agenthelper human ask --message <text> [--title <text>] [--steps "a;b"]
                                [--x <pt> --y <pt> [--width <pt> --height <pt>]]
                                [--timeout <seconds>] [--agent <name>]
          agenthelper human status --id <id>
          agenthelper human cancel --id <id>

        ask submits a request to the running Agent Helper app (launching it in
        the background if needed), shows a floating guidance card at the target
        screen position (top-left origin, points on the primary display), and
        blocks until the human clicks Done or Cancel. Prints JSON:
          {"id":"…","state":"completed|cancelled|timedOut","note":"…"}
        """)
    }

    // MARK: - mcp

    private static func runMCP(_ args: [String]) -> Int32 {
        guard let sub = args.first else {
            return MCPServer.run()
        }
        switch sub {
        case "help", "--help", "-h":
            printMCPUsage()
            return 0
        case "status", "install", "uninstall":
            break
        default:
            printMCPUsage()
            return 2
        }

        let flags = parseFlags(Array(args.dropFirst()))
        let registry = AgentMCPInstallerRegistry.standard()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cliPath = CLIPaths.currentCLIPath()

        if sub == "status" {
            let statuses = registry.statuses(cliPath: cliPath, home: home)
            if flags["json"] != nil {
                let payload: [[String: Any]] = statuses.map { status in
                    var item: [String: Any] = [
                        "agent": status.agent,
                        "displayName": status.displayName,
                        "state": status.state.rawValue,
                        "needsAttention": status.needsAttention,
                    ]
                    if let detail = status.detail { item["detail"] = detail }
                    return item
                }
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                   let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            } else {
                for status in statuses {
                    var line = "\(status.agent): \(status.state.rawValue)"
                    if let detail = status.detail { line += " — \(detail)" }
                    print(line)
                }
            }
            return 0
        }

        let targets: [any AgentMCPInstaller]
        if flags["all"] != nil {
            targets = registry.installers
        } else if let agent = flags["agent"], let installer = registry.installer(for: agent) {
            targets = [installer]
        } else {
            FileHandle.standardError.write(Data("Specify --agent pi or --all.\n".utf8))
            return 2
        }
        var failures = 0
        for installer in targets {
            let status = installer.status(cliPath: cliPath, home: home)
            if status.state == .detectedAbsent {
                print("\(installer.agent): skipped (not detected)")
                continue
            }
            do {
                if sub == "install" {
                    try installer.install(cliPath: cliPath, home: home)
                    print("\(installer.agent): installed")
                    print("  Reload the agent (for pi: /reload or restart) to load the ask_human tool.")
                } else {
                    try installer.uninstall(home: home)
                    print("\(installer.agent): uninstalled")
                }
            } catch {
                failures += 1
                FileHandle.standardError.write(Data("\(installer.agent): failed — \(error.localizedDescription)\n".utf8))
            }
        }
        return failures == 0 ? 0 : 1
    }

    private static func printMCPUsage() {
        print("""
        USAGE
          agenthelper mcp                          run the ask_human MCP server on stdio
          agenthelper mcp status [--json]          show registered MCP configs
          agenthelper mcp install   --agent pi | --all
          agenthelper mcp uninstall --agent pi | --all

        `install` writes the agenthelper stdio MCP server into pi's
        ~/.pi/agent/mcp.json (exposure: direct, timeout: 1800). Other agents:
        add {"command":"<path>/agenthelper","args":["mcp"]} to their MCP config.
        """)
    }

    // MARK: - floating

    private static func runFloating(_ args: [String]) -> Int32 {
        let action = (args.first ?? "status").lowercased()
        switch action {
        case "show", "on":
            return openURL("agenthelper://floating?show=1")
        case "hide", "off":
            return openURL("agenthelper://floating?show=0")
        case "position":
            let position = args.count > 1 ? args[1] : ""
            guard FloatingPosition(rawValue: position) != nil else {
                FileHandle.standardError.write(Data("Usage: agenthelper floating position left|right|dockLeft|dockRight|free\n".utf8))
                return 2
            }
            return openURL("agenthelper://floating?position=\(position)")
        case "status":
            let enabled = readBoolDefault(key: SettingsStore.Keys.floatingWidgetEnabled) ?? true
            let position = readStringDefault(key: SettingsStore.Keys.floatingPosition)
                ?? FloatingPosition.dockRight.rawValue
            print("\(enabled ? "visible" : "hidden") \(position)")
            return 0
        default:
            FileHandle.standardError.write(Data("Usage: agenthelper floating show|hide|status|position <left|right|dockLeft|dockRight|free>\n".utf8))
            return 2
        }
    }

    private static func readStringDefault(key: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", AppInfo.bundleIdentifier, key]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    // MARK: - Helpers

    private static func parseFlags(_ args: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var index = 0
        while index < args.count {
            let arg = args[index]
            if arg.hasPrefix("--") {
                let key = String(arg.dropFirst(2))
                if index + 1 < args.count, !args[index + 1].hasPrefix("--") {
                    result[key] = args[index + 1]
                    index += 2
                } else {
                    result[key] = ""
                    index += 1
                }
            } else {
                index += 1
            }
        }
        return result
    }

    /// Reads up to 64KB of stdin JSON, waiting at most `timeoutMs` milliseconds
    /// in total so the hook never blocks on an open pipe.
    private static func readStdinJSON(timeoutMs: Int) -> [String: Any] {
        let fd = STDIN_FILENO
        if isatty(fd) != 0 { return [:] }
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return [:] }
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var data = Data()
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 64 * 1024 {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000.0)
            if remaining <= 0 { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, Int32(remaining))
            if ready <= 0 { break }
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        guard !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    private static func extractSessionID(from json: [String: Any]) -> String? {
        for key in ["session_id", "sessionId", "session"] {
            if let value = json[key] as? String, !value.isEmpty {
                return value
            }
            if let value = json[key] as? Int {
                return String(value)
            }
        }
        return nil
    }

    private static func debugLog(_ message: String) {
        guard ProcessInfo.processInfo.environment["KEEPAWAKE_DEBUG"] == "1" else { return }
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("AgentHelper-hook.log")
        let formatter = ISO8601DateFormatter()
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if fm.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    private static func printUsage() {
        print("""
        agenthelper — CLI and hook helper for Agent Helper

        USAGE
          agenthelper hook [--tool <id>] --agent <name> --event <Event> [--pid <pid>] [--session <id>]
          agenthelper hooks status [--json]
          agenthelper hooks install --agent <name> | --all
          agenthelper hooks uninstall --agent <name> | --all
          agenthelper ping
          agenthelper main                      open the main window
          agenthelper settings                  open the Settings window
          agenthelper menubar show|hide|status  show/hide the menu bar icon (or print its state)
          agenthelper floating show|hide|status  show/hide the floating status panel (or print its state)
          agenthelper floating position <left|right|dockLeft|dockRight|free>
          agenthelper human ask --message <text> [--title <text>] [--steps "a;b"]
                                [--x <pt> --y <pt> [--width <pt> --height <pt>]]
                                [--timeout <seconds>] [--agent <name>]
          agenthelper human status --id <id> | cancel --id <id>
          agenthelper mcp                       run the ask_human MCP server on stdio
          agenthelper mcp status|install|uninstall [--agent pi|--all] [--json]
          agenthelper doctor
          agenthelper version

        The hook command reads the agent's JSON payload from stdin (when present),
        sends a single line over the Agent Helper socket and always exits 0 so it
        can never disturb the calling agent. --tool defaults to "keep-awake".
        """)
    }

    private static func printHooksUsage() {
        print("""
        USAGE
          agenthelper hooks status [--json]
          agenthelper hooks install --agent <name> | --all
          agenthelper hooks uninstall --agent <name> | --all

        Agents: codex, pi, claude-code, opencode
        """)
    }
}
