import AppCore
import Foundation

public enum CLIPaths {
    public static let cliName = "keepawake"
    public static let appName = "KeepAwake.app"
    public static let marker = "keepawake hook"

    /// Absolute path of the `keepawake` CLI to embed in hook configuration.
    public static func currentCLIPath() -> String {
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            if exe.lastPathComponent == cliName {
                return exe.path
            }
            let sibling = exe.deletingLastPathComponent().appendingPathComponent(cliName)
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                return sibling.path
            }
        }
        if let first = CommandLine.arguments.first, !first.isEmpty {
            let url = URL(fileURLWithPath: first)
            if url.lastPathComponent == cliName { return url.path }
        }
        return "/Applications/\(appName)/Contents/MacOS/\(cliName)"
    }

    /// `<app>/Contents/MacOS/keepawake` → `<app>`; nil when the CLI is not inside an .app.
    public static func appBundleURL(forCLIPath cliPath: String) -> URL? {
        let url = URL(fileURLWithPath: cliPath).resolvingSymlinksInPath()
        let app = url
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // App.app
        return app.pathExtension == "app" ? app : nil
    }
}
