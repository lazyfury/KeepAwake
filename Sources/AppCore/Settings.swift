import Foundation
import Observation

/// Immutable snapshot of all user settings, read by the coordinator.
public struct Settings: Equatable, Sendable {
    public var defaultMode: AwakeMode = .screenOn
    public var defaultDuration: DurationOption = .indefinite
    public var batteryGuardEnabled = false
    public var batteryGuardThreshold = 20
    public var notifyOnAutoStop = true
    public var showCountdownInMenuBar = true
    public var hideMenuBarIcon = false
    // Floating status panel (shell-level)
    public var floatingWidgetEnabled = true
    public var floatingPosition: FloatingPosition = .dockRight
    public var floatingFreeX: Double = 0
    public var floatingFreeY: Double = 0
    // Agents
    public var agentsEnabled = true
    public var agentMode: AwakeMode = .screenOn
    public var agentIdleTTL: TimeInterval = 30 * 60
    public var agentMaxLease: TimeInterval = 12 * 3600
    public var showAgentBadge = true
    public var keepAwakeOnSessionStart = false

    public init() {}
}

/// Observable, UserDefaults-backed settings store. One key per setting keeps
/// values inspectable with `defaults read` and tolerant to schema changes.
@MainActor
@Observable
public final class SettingsStore {
    public enum Keys {
        public static let prefix = "ka."
        public static let defaultMode = prefix + "defaultMode"
        public static let defaultDuration = prefix + "defaultDurationSeconds"
        public static let batteryGuardEnabled = prefix + "batteryGuardEnabled"
        public static let batteryGuardThreshold = prefix + "batteryGuardThreshold"
        public static let notifyOnAutoStop = prefix + "notifyOnAutoStop"
        public static let showCountdownInMenuBar = prefix + "showCountdownInMenuBar"
        public static let hideMenuBarIcon = prefix + "hideMenuBarIcon"
        public static let floatingWidgetEnabled = prefix + "floatingWidgetEnabled"
        public static let floatingPosition = prefix + "floatingPosition"
        public static let floatingFreeX = prefix + "floatingFreeX"
        public static let floatingFreeY = prefix + "floatingFreeY"
        public static let agentsEnabled = prefix + "agentsEnabled"
        public static let agentMode = prefix + "agentMode"
        public static let agentIdleTTL = prefix + "agentIdleTTL"
        public static let agentMaxLease = prefix + "agentMaxLease"
        public static let showAgentBadge = prefix + "showAgentBadge"
        public static let keepAwakeOnSessionStart = prefix + "keepAwakeOnSessionStart"
    }

    @ObservationIgnored private let defaults: UserDefaults

    public var defaultMode: AwakeMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Keys.defaultMode) }
    }

    public var defaultDuration: DurationOption {
        didSet {
            defaults.set(Int(defaultDuration.seconds ?? 0), forKey: Keys.defaultDuration)
        }
    }

    public var batteryGuardEnabled: Bool {
        didSet { defaults.set(batteryGuardEnabled, forKey: Keys.batteryGuardEnabled) }
    }

    public var batteryGuardThreshold: Int {
        didSet {
            let clamped = min(90, max(5, batteryGuardThreshold))
            if clamped != batteryGuardThreshold {
                batteryGuardThreshold = clamped
            }
            defaults.set(batteryGuardThreshold, forKey: Keys.batteryGuardThreshold)
        }
    }

    public var notifyOnAutoStop: Bool {
        didSet { defaults.set(notifyOnAutoStop, forKey: Keys.notifyOnAutoStop) }
    }

    public var showCountdownInMenuBar: Bool {
        didSet { defaults.set(showCountdownInMenuBar, forKey: Keys.showCountdownInMenuBar) }
    }

    /// Hides the status bar item while the app keeps running in the background.
    /// Recovery: Settings via `agenthelper://settings` or `agenthelper settings`.
    public var hideMenuBarIcon: Bool {
        didSet { defaults.set(hideMenuBarIcon, forKey: Keys.hideMenuBarIcon) }
    }

    /// Desktop floating status panel (independent of the menu bar icon).
    public var floatingWidgetEnabled: Bool {
        didSet { defaults.set(floatingWidgetEnabled, forKey: Keys.floatingWidgetEnabled) }
    }

    public var floatingPosition: FloatingPosition {
        didSet { defaults.set(floatingPosition.rawValue, forKey: Keys.floatingPosition) }
    }

    /// Origin of the panel in Cocoa screen coordinates, used when `floatingPosition == .free`.
    public var floatingFreeX: Double {
        didSet { defaults.set(floatingFreeX, forKey: Keys.floatingFreeX) }
    }

    public var floatingFreeY: Double {
        didSet { defaults.set(floatingFreeY, forKey: Keys.floatingFreeY) }
    }

    public var agentsEnabled: Bool {
        didSet { defaults.set(agentsEnabled, forKey: Keys.agentsEnabled) }
    }

    public var agentMode: AwakeMode {
        didSet { defaults.set(agentMode.rawValue, forKey: Keys.agentMode) }
    }

    public var agentIdleTTL: TimeInterval {
        didSet {
            let clamped = min(120 * 60, max(5 * 60, agentIdleTTL))
            if clamped != agentIdleTTL {
                agentIdleTTL = clamped
            }
            defaults.set(Int(agentIdleTTL), forKey: Keys.agentIdleTTL)
        }
    }

    public var agentMaxLease: TimeInterval {
        didSet { defaults.set(Int(agentMaxLease), forKey: Keys.agentMaxLease) }
    }

    public var showAgentBadge: Bool {
        didSet { defaults.set(showAgentBadge, forKey: Keys.showAgentBadge) }
    }

    public var keepAwakeOnSessionStart: Bool {
        didSet { defaults.set(keepAwakeOnSessionStart, forKey: Keys.keepAwakeOnSessionStart) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        self.defaultMode = (defaults.string(forKey: Keys.defaultMode))
            .flatMap(AwakeMode.init(rawValue:)) ?? .screenOn

        let durationSeconds = defaults.object(forKey: Keys.defaultDuration) as? Int ?? 0
        self.defaultDuration = durationSeconds > 0
            ? .minutes(max(1, durationSeconds / 60))
            : .indefinite

        self.batteryGuardEnabled = defaults.object(forKey: Keys.batteryGuardEnabled) as? Bool ?? false
        self.batteryGuardThreshold = defaults.object(forKey: Keys.batteryGuardThreshold) as? Int ?? 20
        self.notifyOnAutoStop = defaults.object(forKey: Keys.notifyOnAutoStop) as? Bool ?? true
        self.showCountdownInMenuBar = defaults.object(forKey: Keys.showCountdownInMenuBar) as? Bool ?? true
        self.hideMenuBarIcon = defaults.object(forKey: Keys.hideMenuBarIcon) as? Bool ?? false
        self.floatingWidgetEnabled = defaults.object(forKey: Keys.floatingWidgetEnabled) as? Bool ?? true
        self.floatingPosition = (defaults.string(forKey: Keys.floatingPosition))
            .flatMap(FloatingPosition.init(rawValue:)) ?? .dockRight
        self.floatingFreeX = defaults.object(forKey: Keys.floatingFreeX) as? Double ?? 0
        self.floatingFreeY = defaults.object(forKey: Keys.floatingFreeY) as? Double ?? 0

        self.agentsEnabled = defaults.object(forKey: Keys.agentsEnabled) as? Bool ?? true
        self.agentMode = (defaults.string(forKey: Keys.agentMode))
            .flatMap(AwakeMode.init(rawValue:)) ?? .screenOn
        self.agentIdleTTL = defaults.object(forKey: Keys.agentIdleTTL) as? TimeInterval ?? 30 * 60
        self.agentMaxLease = defaults.object(forKey: Keys.agentMaxLease) as? TimeInterval ?? 12 * 3600
        self.showAgentBadge = defaults.object(forKey: Keys.showAgentBadge) as? Bool ?? true
        self.keepAwakeOnSessionStart = defaults.object(forKey: Keys.keepAwakeOnSessionStart) as? Bool ?? false
    }

    /// Copies KeepAwake ≤ 1.x preferences (old bundle id) into the new domain on
    /// first launch. No-op when the new domain already has settings.
    public static func migrateLegacyDefaultsIfNeeded(
        to defaults: UserDefaults,
        from legacySuiteName: String = AppInfo.legacyBundleIdentifier
    ) {
        let allKeys = [
            Keys.defaultMode, Keys.defaultDuration, Keys.batteryGuardEnabled,
            Keys.batteryGuardThreshold, Keys.notifyOnAutoStop, Keys.showCountdownInMenuBar,
            Keys.hideMenuBarIcon, Keys.floatingWidgetEnabled, Keys.floatingPosition,
            Keys.floatingFreeX, Keys.floatingFreeY, Keys.agentsEnabled, Keys.agentMode,
            Keys.agentIdleTTL, Keys.agentMaxLease, Keys.showAgentBadge, Keys.keepAwakeOnSessionStart,
        ]
        // Only migrate into an empty new domain; checking a single key (e.g.
        // defaultMode, which is rarely written) would re-run the migration and
        // overwrite newer values.
        let alreadyHasSettings = allKeys.contains { defaults.object(forKey: $0) != nil }
        guard !alreadyHasSettings,
              let legacy = UserDefaults(suiteName: legacySuiteName) else { return }
        for key in allKeys {
            if let value = legacy.object(forKey: key) {
                defaults.set(value, forKey: key)
            }
        }
    }

    public var snapshot: Settings {
        var s = Settings()
        s.defaultMode = defaultMode
        s.defaultDuration = defaultDuration
        s.batteryGuardEnabled = batteryGuardEnabled
        s.batteryGuardThreshold = batteryGuardThreshold
        s.notifyOnAutoStop = notifyOnAutoStop
        s.showCountdownInMenuBar = showCountdownInMenuBar
        s.hideMenuBarIcon = hideMenuBarIcon
        s.floatingWidgetEnabled = floatingWidgetEnabled
        s.floatingPosition = floatingPosition
        s.floatingFreeX = floatingFreeX
        s.floatingFreeY = floatingFreeY
        s.agentsEnabled = agentsEnabled
        s.agentMode = agentMode
        s.agentIdleTTL = agentIdleTTL
        s.agentMaxLease = agentMaxLease
        s.showAgentBadge = showAgentBadge
        s.keepAwakeOnSessionStart = keepAwakeOnSessionStart
        return s
    }
}
