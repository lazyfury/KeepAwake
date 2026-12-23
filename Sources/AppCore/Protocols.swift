import Foundation

public struct AssertionToken: Equatable, Sendable {
    public let id: UInt32

    public init(id: UInt32) {
        self.id = id
    }
}

public enum PowerAssertionError: Error, Equatable, Sendable {
    case createFailed(code: Int32)
}

/// Abstraction over IOKit power assertions so the domain layer stays testable.
@MainActor
public protocol AssertionDriving: AnyObject {
    func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken
    func release(_ token: AssertionToken)
    /// Optional wake-the-display hook invoked when a session starts (no-op default).
    func declareUserActivity()
    /// Optional counterpart that releases any transient user-activity assertion.
    func releaseUserActivity()
}

public extension AssertionDriving {
    func declareUserActivity() {}
    func releaseUserActivity() {}
}

public enum PowerSource: Equatable, Sendable {
    case ac
    case battery
    case unknown
}

public struct PowerSnapshot: Equatable, Sendable {
    public var source: PowerSource
    /// 0...100, nil on desktops without a battery.
    public var batteryPercent: Int?

    public init(source: PowerSource, batteryPercent: Int? = nil) {
        self.source = source
        self.batteryPercent = batteryPercent
    }

    public static let unknown = PowerSnapshot(source: .unknown, batteryPercent: nil)

    public var isOnBattery: Bool { source == .battery }
}

@MainActor
public protocol PowerSourceReading: AnyObject {
    var snapshot: PowerSnapshot { get }
    var onChange: (() -> Void)? { get set }
}

public protocol Clock: Sendable {
    var now: Date { get }
}

public struct SystemClock: Clock {
    public init() {}
    public var now: Date { Date() }
}

public enum AwakeNotification: Equatable, Sendable {
    case timerExpired
    case batteryLow(Int)
    case agentRetentionLimit(agent: String)
}

@MainActor
public protocol Notifying: AnyObject {
    func requestAuthorizationIfNeeded()
    func notify(_ event: AwakeNotification)
}

/// Test/dummy notifier.
@MainActor
public final class NoopNotifier: Notifying {
    public init() {}
    public func requestAuthorizationIfNeeded() {}
    public func notify(_ event: AwakeNotification) {}
}
