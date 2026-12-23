import Foundation

public enum DurationOption: Equatable, Hashable, Sendable, Codable {
    case indefinite
    case minutes(Int)

    public var seconds: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .minutes(let m): return TimeInterval(m * 60)
        }
    }

    public static let presets: [DurationOption] = [
        .indefinite, .minutes(15), .minutes(30), .minutes(60), .minutes(120),
    ]

    /// Compact chip title such as `15m`, `1h`, `∞`.
    public var chipTitle: String {
        switch self {
        case .indefinite:
            return "∞"
        case .minutes(let m):
            if m >= 60 && m % 60 == 0 { return "\(m / 60)h" }
            return "\(m)m"
        }
    }

    /// Longer label for menus, e.g. `1 hour`.
    public var title: String {
        switch self {
        case .indefinite:
            return L10n.t("Never")
        case .minutes(let m):
            if m == 60 { return L10n.t("1 hour") }
            if m % 60 == 0 { return L10n.format("%d hours", m / 60) }
            return L10n.format("%d min", m)
        }
    }
}

/// A manual keep-awake session. End is stored as an absolute date to avoid timer drift.
public struct AwakeSession: Equatable, Sendable {
    public var mode: AwakeMode
    public var startedAt: Date
    public var end: SessionEnd

    public init(mode: AwakeMode, startedAt: Date, end: SessionEnd) {
        self.mode = mode
        self.startedAt = startedAt
        self.end = end
    }

    /// Seconds left, or nil when the session is indefinite.
    public func remaining(now: Date) -> TimeInterval? {
        switch end {
        case .indefinite: return nil
        case .at(let date): return max(0, date.timeIntervalSince(now))
        }
    }

    public func isExpired(now: Date) -> Bool {
        switch end {
        case .indefinite: return false
        case .at(let date): return now >= date
        }
    }
}

public enum SessionEnd: Equatable, Sendable {
    case indefinite
    case at(Date)
}

public enum StopReason: Equatable, Sendable {
    case manual
    case timerExpired
    case batteryLow(Int)
    case agentIdle
    case suppressed
    case batteryPaused
    case retentionLimit(agent: String)
    case failed(String)
}

/// Formats a remaining duration for compact menu bar display (`59:12`, `1:12`).
public enum DurationFormat {
    public static func menuBar(_ remaining: TimeInterval) -> String {
        let total = Int(remaining.rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d", hours, minutes)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Full format for the popover (`59:12`, `1:12:40`).
    public static func full(_ remaining: TimeInterval) -> String {
        let total = Int(remaining.rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
