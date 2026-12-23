import Foundation
import Testing
@testable import AgentHookKit

struct PiMCPInstallerTests {
    private func tempHome() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ah-mcp-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func detectedAbsentWithoutPiDirectory() {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = PiMCPInstaller()
        #expect(!installer.isDetected(home: home))
        let status = installer.status(cliPath: "/tmp/agenthelper", home: home)
        #expect(status.state == .detectedAbsent)
    }

    @Test func installMergesAndPreservesExistingConfig() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let piDir = home.appendingPathComponent(".pi/agent")
        try FileManager.default.createDirectory(at: piDir, withIntermediateDirectories: true)
        let configURL = piDir.appendingPathComponent("mcp.json")
        let existing = """
        {
          "mcpServers": {
            "filesystem": { "command": "npx", "args": ["server-filesystem"] }
          },
          "otherSetting": true
        }
        """
        try existing.write(to: configURL, atomically: true, encoding: .utf8)

        let installer = PiMCPInstaller()
        try installer.install(cliPath: "/Applications/Agent Helper.app/Contents/MacOS/agenthelper", home: home)

        let data = try Data(contentsOf: configURL)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["otherSetting"] as? Bool == true)
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect(servers["filesystem"] != nil)
        let entry = try #require(servers["agenthelper"] as? [String: Any])
        #expect(entry["command"] as? String == "/Applications/Agent Helper.app/Contents/MacOS/agenthelper")
        #expect(entry["args"] as? [String] == ["mcp"])
        #expect(entry["exposure"] as? String == "direct")
        #expect(entry["timeout"] as? Int == 1800)

        let status = installer.status(cliPath: "/Applications/Agent Helper.app/Contents/MacOS/agenthelper", home: home)
        #expect(status.state == .installed)

        // A different CLI path is flagged for reinstall.
        let stale = installer.status(cliPath: "/tmp/other/agenthelper", home: home)
        #expect(stale.state == .notInstalled)
        #expect(stale.needsAttention)

        // Reinstalling updates the path.
        try installer.install(cliPath: "/tmp/other/agenthelper", home: home)
        #expect(installer.status(cliPath: "/tmp/other/agenthelper", home: home).state == .installed)

        try installer.uninstall(home: home)
        let after = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any]
        let remaining = after?["mcpServers"] as? [String: Any]
        #expect(remaining?["agenthelper"] == nil)
        #expect(remaining?["filesystem"] != nil)
        #expect(installer.status(cliPath: "/tmp/other/agenthelper", home: home).state == .notInstalled)
    }

    @Test func installCreatesFileAndUninstallRemovesEmptyRoot() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let piDir = home.appendingPathComponent(".pi/agent")
        try FileManager.default.createDirectory(at: piDir, withIntermediateDirectories: true)
        let installer = PiMCPInstaller()
        try installer.install(cliPath: "/tmp/agenthelper", home: home)
        #expect(installer.status(cliPath: "/tmp/agenthelper", home: home).state == .installed)
        try installer.uninstall(home: home)
        let configURL = piDir.appendingPathComponent("mcp.json")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any]
        #expect(root?.isEmpty == true)
    }

    @Test func invalidJSONIsRejectedUntouched() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let piDir = home.appendingPathComponent(".pi/agent")
        try FileManager.default.createDirectory(at: piDir, withIntermediateDirectories: true)
        let configURL = piDir.appendingPathComponent("mcp.json")
        let invalid = "{ not json"
        try invalid.write(to: configURL, atomically: true, encoding: .utf8)
        let installer = PiMCPInstaller()

        #expect(throws: HookInstallError.invalidJSON(configURL.path)) {
            try installer.install(cliPath: "/tmp/agenthelper", home: home)
        }
        let contents = try String(contentsOf: configURL, encoding: .utf8)
        #expect(contents == invalid)
        let status = installer.status(cliPath: "/tmp/agenthelper", home: home)
        #expect(status.state == .notInstalled)
        #expect(status.needsAttention)
    }

    @Test func registryResolvesPi() {
        let registry = AgentMCPInstallerRegistry.standard()
        #expect(registry.installer(for: "pi") != nil)
        #expect(registry.installer(for: "unknown") == nil)
    }
}
