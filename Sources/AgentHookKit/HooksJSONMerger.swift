import AppCore
import Foundation

/// Shared installer logic for agents whose hooks live in a JSON file with the
/// `{ "hooks": { "<Event>": [ { "hooks": [ { "type": "command", "command": ..., "timeout": 3 } ] } ] } }`
/// shape (Codex CLI `hooks.json` and Claude Code `settings.json`).
enum HooksJSONMerger {
    static let timeoutSeconds = 3

    // MARK: Command construction

    static func singleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `/bin/sh -c '<cli> hook --tool <tool> --agent <agent> --event <event>'`
    /// PID is auto-detected by the CLI from the process ancestry, so no shell
    /// expansion is needed inside the command.
    static func command(cliPath: String, tool: String, agent: String, event: String) -> String {
        let args = "hook --tool \(tool) --agent \(agent) --event \(event)"
        if !cliPath.contains("'") {
            return "/bin/sh -c '\(cliPath) \(args)'"
        }
        let inner = "\(singleQuote(cliPath)) \(args)"
        return "/bin/sh -c \(singleQuote(inner))"
    }

    /// Matches entries written by Agent Helper (any tool) and by the legacy
    /// KeepAwake ≤ 1.x CLI (`keepawake hook --agent <agent> --event <event>`),
    /// so reinstalling or uninstalling cleans up old commands too.
    static func isOurCommand(_ command: String?, agent: String, tool: String) -> Bool {
        guard let command else { return false }
        guard command.contains("--agent \(agent)") else { return false }
        let isNewFormat = command.contains("agenthelper") && command.contains("hook")
            && command.contains("--tool \(tool)")
        let isLegacyKeepAwake = tool == CLIPaths.keepAwakeToolID
            && command.contains("keepawake hook")
        return isNewFormat || isLegacyKeepAwake
    }

    // MARK: File access

    static func loadRoot(from fileURL: URL) throws -> [String: Any] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return [:] }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw HookInstallError.invalidJSON(fileURL.path)
        }
        return root
    }

    static func backupIfNeeded(fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let backup = fileURL.path + ".keepawake-backup"
        guard !fm.fileExists(atPath: backup) else { return }
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            try? data.write(to: URL(fileURLWithPath: backup), options: .atomic)
            if let attributes = try? fm.attributesOfItem(atPath: fileURL.path),
               let permissions = attributes[.posixPermissions] {
                try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: backup)
            }
        }
    }

    static func write(root: [String: Any], to fileURL: URL) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            var data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            data.append(0x0A)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw HookInstallError.io(error.localizedDescription)
        }
    }

    // MARK: Merge operations

    static func install(
        events: [String],
        agent: String,
        tool: String,
        cliPath: String,
        fileURL: URL
    ) throws {
        var root: [String: Any]
        do {
            root = try loadRoot(from: fileURL)
        } catch let error as HookInstallError {
            throw error
        }

        backupIfNeeded(fileURL: fileURL)

        // Refuse to clobber unexpected shapes (e.g. "hooks": "oops").
        if let existingHooks = root["hooks"], !(existingHooks is [String: Any]) {
            throw HookInstallError.invalidJSON(fileURL.path)
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in events {
            if let existingEvent = hooks[event], !(existingEvent is [[String: Any]]) {
                throw HookInstallError.invalidJSON(fileURL.path)
            }
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups = removeOurHooks(from: groups, agent: agent, tool: tool)
            let entry: [String: Any] = [
                "type": "command",
                "command": command(cliPath: cliPath, tool: tool, agent: agent, event: event),
                "timeout": timeoutSeconds,
            ]
            groups.append(["hooks": [entry]])
            hooks[event] = groups
        }
        root["hooks"] = hooks
        try write(root: root, to: fileURL)
    }

    static func uninstall(events: [String], agent: String, tool: String, fileURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        var root: [String: Any]
        do {
            root = try loadRoot(from: fileURL)
        } catch let error as HookInstallError {
            throw error
        }
        guard var hooks = root["hooks"] as? [String: Any] else {
            cleanupIfEmpty(root: root, fileURL: fileURL)
            return
        }
        for event in events {
            guard let groups = hooks[event] as? [[String: Any]] else { continue }
            let remaining = removeOurHooks(from: groups, agent: agent, tool: tool)
            if remaining.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = remaining
            }
        }
        // Also sweep any event keys we did not explicitly list (e.g. old versions).
        for key in Array(hooks.keys) {
            guard let groups = hooks[key] as? [[String: Any]] else { continue }
            let remaining = removeOurHooks(from: groups, agent: agent, tool: tool)
            if remaining.isEmpty { hooks.removeValue(forKey: key) } else { hooks[key] = remaining }
        }
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        if root.isEmpty {
            try? fm.removeItem(at: fileURL)
            try? fm.removeItem(atPath: fileURL.path + ".keepawake-backup")
        } else {
            try write(root: root, to: fileURL)
        }
    }

    /// Installed means every expected event is wired to *this* CLI path. Hooks
    /// pointing at an old location (app moved) return false so the UI offers
    /// "Install" again; `hasAnyHook` distinguishes that case for the detail text.
    static func isInstalled(events: [String], agent: String, tool: String, cliPath: String, fileURL: URL) -> Bool {
        guard let root = try? loadRoot(from: fileURL),
              let hooks = root["hooks"] as? [String: Any] else { return false }
        for event in events {
            guard let groups = hooks[event] as? [[String: Any]] else { return false }
            let expected = command(cliPath: cliPath, tool: tool, agent: agent, event: event)
            let hasCurrent = groups.contains { group in
                let inner = group["hooks"] as? [[String: Any]] ?? []
                return inner.contains { ($0["command"] as? String) == expected }
            }
            if !hasCurrent { return false }
        }
        return true
    }

    /// True when any hook entry for this agent carries our marker (regardless of
    /// which CLI path it points at).
    static func hasAnyHook(agent: String, tool: String, fileURL: URL) -> Bool {
        guard let root = try? loadRoot(from: fileURL),
              let hooks = root["hooks"] as? [String: Any] else { return false }
        for (_, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            for group in groups {
                let inner = group["hooks"] as? [[String: Any]] ?? []
                if inner.contains(where: { isOurCommand($0["command"] as? String, agent: agent, tool: tool) }) {
                    return true
                }
            }
        }
        return false
    }

    private static func removeOurHooks(from groups: [[String: Any]], agent: String, tool: String) -> [[String: Any]] {
        groups.compactMap { group in
            guard var inner = group["hooks"] as? [[String: Any]] else { return group }
            inner.removeAll { isOurCommand($0["command"] as? String, agent: agent, tool: tool) }
            if inner.isEmpty { return nil }
            var updated = group
            updated["hooks"] = inner
            return updated
        }
    }

    private static func cleanupIfEmpty(root: [String: Any], fileURL: URL) {
        if root.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(atPath: fileURL.path + ".keepawake-backup")
        }
    }
}
