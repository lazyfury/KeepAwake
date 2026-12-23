import Foundation
import Testing
@testable import AppCore

@MainActor
final class FakeDriver: AssertionDriving {
    struct Action: Equatable {
        var kind: String
        var mode: AwakeMode?
        var reason: String?
        var tokenID: UInt32?
    }

    var actions: [Action] = []
    var nextID: UInt32 = 1
    var failAcquire = false
    var declaredActivity = 0

    func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken {
        if failAcquire {
            actions.append(Action(kind: "acquire-fail", mode: mode, reason: reason, tokenID: nil))
            throw PowerAssertionError.createFailed(code: -1)
        }
        let token = AssertionToken(id: nextID)
        nextID += 1
        actions.append(Action(kind: "acquire", mode: mode, reason: reason, tokenID: token.id))
        return token
    }

    func release(_ token: AssertionToken) {
        actions.append(Action(kind: "release", mode: nil, reason: nil, tokenID: token.id))
    }

    func declareUserActivity() {
        declaredActivity += 1
    }

    var kinds: [String] { actions.map(\.kind) }
    var activeTokenCount: Int { actions.filter { $0.kind == "acquire" }.count - actions.filter { $0.kind == "release" }.count }
}

@MainActor
final class FakePower: PowerSourceReading {
    var snapshot: PowerSnapshot = PowerSnapshot(source: .ac, batteryPercent: nil)
    var onChange: (() -> Void)?
}

@MainActor
final class FakeNotifier: Notifying {
    var requestCount = 0
    var events: [AwakeNotification] = []

    func requestAuthorizationIfNeeded() {
        requestCount += 1
    }

    func notify(_ event: AwakeNotification) {
        events.append(event)
    }
}

final class FakeClock: Clock, @unchecked Sendable {
    var now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.now = now
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

/// Mutable boxes so the coordinator's closures can read test-controlled state.
@MainActor
final class TestBox {
    var settings = Settings()
    var liveness: (Int32, UInt64?) -> Bool = { _, _ in true }
    var deadPids: Set<Int32> = []
}

@MainActor
struct TestEnvironment {
    let driver = FakeDriver()
    let power = FakePower()
    let clock = FakeClock()
    let notifier = FakeNotifier()
    let box = TestBox()
    let coordinator: AwakeCoordinator

    init() {
        let driver = self.driver
        let power = self.power
        let clock = self.clock
        let notifier = self.notifier
        let box = self.box
        self.coordinator = AwakeCoordinator(
            driver: driver,
            power: power,
            clock: clock,
            notifier: notifier,
            settings: { box.settings },
            isProcessAlive: { pid, _ in
                if box.deadPids.contains(pid) { return false }
                return box.liveness(pid, nil)
            }
        )
    }
}
