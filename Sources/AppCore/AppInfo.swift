import Foundation

public enum AppInfo {
    public static let version = "2.0.0"
    public static let bundleIdentifier = "com.suke.agenthelper"
    public static let appName = "Agent Helper"
    /// Preferences domain used by KeepAwake ≤ 1.x; migrated once on first launch.
    public static let legacyBundleIdentifier = "com.suke.keepawake"
}
