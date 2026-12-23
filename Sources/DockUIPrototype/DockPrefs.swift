import Foundation

/// Backup of the two `com.apple.dock` keys the prototype touches. Stored once, restored on exit.
struct DockPrefBackup: Codable {
    struct Entry: Codable {
        let existed: Bool
        let type: String?
        let value: String?
    }

    let autohide: Entry
    let autohideDelay: Entry
}

enum DockPrefsError: Error, CustomStringConvertible {
    case noBackup
    case defaultsFailed(command: String, output: String)

    var description: String {
        switch self {
        case .noBackup:
            return "no Dock backup found (was the prototype ever enabled?)"
        case let .defaultsFailed(command, output):
            return "defaults \(command) failed: \(output)"
        }
    }
}

/// Hides the system Dock by turning on auto-hide with a 1000s reveal delay, the same technique
/// WinShell uses. Every change is backed up first and restored by `restore()`.
struct DockPrefs {
    static let domain = "com.apple.dock"
    static let autohideKey = "autohide"
    static let delayKey = "autohide-delay"

    let stateDirectory: URL
    let backupURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        stateDirectory = support.appendingPathComponent("DockUIPrototype", isDirectory: true)
        backupURL = stateDirectory.appendingPathComponent("backup.json")
    }

    var hasBackup: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    @discardableResult
    private func runDefaults(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, text)
    }

    private func checkedDefaults(_ arguments: [String]) throws {
        let result = runDefaults(arguments)
        guard result.status == 0 else {
            throw DockPrefsError.defaultsFailed(command: arguments.joined(separator: " "), output: result.output)
        }
    }

    private func readEntry(key: String) -> DockPrefBackup.Entry {
        let typeResult = runDefaults(["read-type", Self.domain, key])
        guard typeResult.status == 0 else {
            return DockPrefBackup.Entry(existed: false, type: nil, value: nil)
        }
        let type = typeResult.output.replacingOccurrences(of: "Type is ", with: "")
        let valueResult = runDefaults(["read", Self.domain, key])
        return DockPrefBackup.Entry(existed: true, type: type, value: valueResult.output)
    }

    private func writeEntry(key: String, entry: DockPrefBackup.Entry) throws {
        guard entry.existed, let type = entry.type, let rawValue = entry.value else {
            // Deleting a key that is already absent is not an error.
            _ = runDefaults(["delete", Self.domain, key])
            return
        }
        switch type {
        case "boolean":
            // `defaults read` prints 1/0, while `defaults write -bool` only accepts true/false.
            let lower = rawValue.lowercased()
            let value = (lower == "1" || lower == "true" || lower == "yes") ? "true" : "false"
            try checkedDefaults(["write", Self.domain, key, "-bool", value])
        case "float":
            try checkedDefaults(["write", Self.domain, key, "-float", rawValue])
        case "integer":
            try checkedDefaults(["write", Self.domain, key, "-int", rawValue])
        case "string":
            try checkedDefaults(["write", Self.domain, key, "-string", rawValue])
        default:
            try checkedDefaults(["write", Self.domain, key, "-string", rawValue])
        }
    }

    private func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        try? process.run()
        process.waitUntilExit()
    }

    /// Persist the original values once, then hide the Dock and restart it.
    func hideDock() throws {
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        if !hasBackup {
            let backup = DockPrefBackup(
                autohide: readEntry(key: Self.autohideKey),
                autohideDelay: readEntry(key: Self.delayKey)
            )
            let data = try JSONEncoder().encode(backup)
            try data.write(to: backupURL, options: .atomic)
        }
        try checkedDefaults(["write", Self.domain, Self.autohideKey, "-bool", "true"])
        try checkedDefaults(["write", Self.domain, Self.delayKey, "-float", "1000"])
        restartDock()
    }

    /// Restore the original values (or remove the keys if they did not exist) and restart the Dock.
    func restore() throws {
        guard hasBackup else { throw DockPrefsError.noBackup }
        let data = try Data(contentsOf: backupURL)
        let backup = try JSONDecoder().decode(DockPrefBackup.self, from: data)
        try writeEntry(key: Self.autohideKey, entry: backup.autohide)
        try writeEntry(key: Self.delayKey, entry: backup.autohideDelay)
        try FileManager.default.removeItem(at: backupURL)
        restartDock()
    }
}
