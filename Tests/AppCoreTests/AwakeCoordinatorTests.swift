import Foundation
import Testing
@testable import AppCore

@MainActor
struct AwakeCoordinatorTests {
    // MARK: Manual session

    @Test func startManualIndefiniteAcquiresAssertion() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(env.coordinator.isActive)
        #expect(env.coordinator.appliedMode == .screenOn)
        #expect(env.coordinator.manual != nil)
        #expect(env.coordinator.manual?.remaining(now: env.clock.now) == nil)
        #expect(env.driver.kinds == ["acquire"])
        #expect(env.driver.actions.first?.mode == .screenOn)
        #expect(env.driver.actions.first?.reason == "Agent Helper: manual")
        #expect(env.driver.declaredActivity == 1)
        #expect(env.notifier.requestCount >= 1)

        env.coordinator.stopAllManually()
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.manual == nil)
        #expect(env.driver.kinds == ["acquire", "release"])
        #expect(env.driver.actions.last?.tokenID == 1)
        #expect(env.driver.activeTokenCount == 0)
    }

    @Test func timedSessionExpiresOnTickAndNotifies() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .systemOnly, duration: .minutes(15))
        #expect(env.coordinator.manual?.remaining(now: env.clock.now) == 900)

        env.clock.advance(899)
        env.coordinator.tick()
        #expect(env.coordinator.manual != nil)
        #expect(env.coordinator.isActive)
        #expect(env.notifier.events.isEmpty)

        env.clock.advance(1)
        env.coordinator.tick()
        #expect(env.coordinator.manual == nil)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events == [.timerExpired])
        #expect(env.driver.kinds == ["acquire", "release"])
    }

    @Test func timerExpiryHonoursNotificationSetting() {
        let env = TestEnvironment()
        env.box.settings.notifyOnAutoStop = false
        env.coordinator.startManual(mode: .screenOn, duration: .minutes(1))
        env.clock.advance(61)
        env.coordinator.tick()
        #expect(env.coordinator.manual == nil)
        #expect(env.notifier.events.isEmpty)
    }

    @Test func setManualDurationReschedulesFromNow() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .screenOn, duration: .minutes(15))
        env.clock.advance(600)
        env.coordinator.setManualDuration(.minutes(30))
        #expect(env.coordinator.manual?.remaining(now: env.clock.now) == 1800)
        #expect(env.coordinator.manualDurationOption == .minutes(30))
        env.coordinator.setManualDuration(.indefinite)
        #expect(env.coordinator.manual?.remaining(now: env.clock.now) == nil)
        #expect(env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire"])
    }

    @Test func modeChangeAcquiresNewBeforeReleasingOld() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        env.coordinator.setManualMode(.systemOnly)
        #expect(env.coordinator.appliedMode == .systemOnly)
        #expect(env.coordinator.manual?.mode == .systemOnly)
        #expect(env.driver.kinds == ["acquire", "acquire", "release"])
        #expect(env.driver.actions[1].mode == .systemOnly)
        #expect(env.driver.actions[2].tokenID == 1)
        #expect(env.driver.activeTokenCount == 1)
    }

    @Test func modeChangeFailureKeepsOldAssertionAndRollsBack() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        env.driver.failAcquire = true
        env.coordinator.setManualMode(.systemOnly)

        #expect(env.coordinator.lastError != nil)
        #expect(env.coordinator.appliedMode == .screenOn)
        #expect(env.coordinator.manual?.mode == .screenOn)
        #expect(env.driver.kinds == ["acquire", "acquire-fail"])
        #expect(env.driver.activeTokenCount == 1)

        // The retry after rollback should find nothing to change and clear the error.
        env.coordinator.tick()
        #expect(env.coordinator.lastError == nil)
        #expect(env.coordinator.isActive)
    }

    @Test func acquireFailureAtStartRollsBackManualSession() {
        let env = TestEnvironment()
        env.driver.failAcquire = true
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.manual == nil)
        #expect(env.coordinator.lastError != nil)
        #expect(env.driver.kinds == ["acquire-fail"])

        env.driver.failAcquire = false
        env.coordinator.tick()
        #expect(!env.coordinator.isActive)
    }

    // MARK: Agent leases

    @Test func agentLeaseLifecycle() {
        let env = TestEnvironment()
        env.box.settings.agentMode = .systemOnly
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 123, pidStart: 1)
        #expect(env.coordinator.isActive)
        #expect(env.coordinator.appliedMode == .systemOnly)
        #expect(env.coordinator.leases.count == 1)
        #expect(env.driver.actions.first?.reason == "Agent Helper: agent(codex)")

        env.clock.advance(10)
        env.coordinator.refreshAgentLease(key: "codex:s1", agent: "codex", pid: 123, pidStart: 1)
        #expect(env.driver.kinds == ["acquire"])
        #expect(env.coordinator.leases.first?.lastEventAt == env.clock.now)

        env.coordinator.endAgentLease(key: "codex:s1")
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.leases.isEmpty)
        #expect(env.driver.kinds == ["acquire", "release"])
    }

    @Test func multipleLeasesReleaseOnlyAfterLastOneEnds() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.beginAgentLease(key: "codex:s2", agent: "codex", pid: 2, pidStart: 1)
        env.coordinator.beginAgentLease(key: "pi:pid-3", agent: "pi", pid: 3, pidStart: 1)
        #expect(env.coordinator.leases.count == 3)
        #expect(env.driver.kinds == ["acquire"])

        env.coordinator.endAgentLease(key: "codex:s1")
        #expect(env.coordinator.isActive)
        env.coordinator.endAgentLease(key: "pi:pid-3")
        #expect(env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire"])

        env.coordinator.endAgentLease(key: "codex:s2")
        #expect(!env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire", "release"])
    }

    @Test func unionModePrefersScreenOnAcrossSources() {
        let env = TestEnvironment()
        env.box.settings.agentMode = .screenOn
        env.coordinator.startManual(mode: .systemOnly, duration: .indefinite)
        #expect(env.coordinator.appliedMode == .systemOnly)

        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        #expect(env.coordinator.appliedMode == .screenOn)
        #expect(env.coordinator.manual?.mode == .systemOnly)
        #expect(env.driver.kinds == ["acquire", "acquire", "release"])

        env.coordinator.endAgentLease(key: "codex:s1")
        #expect(env.coordinator.appliedMode == .systemOnly)
        #expect(env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire", "acquire", "release", "acquire", "release"])
        #expect(env.driver.activeTokenCount == 1)
    }

    @Test func suppressionStopsEverythingUntilNextBegin() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.stopAllManually()
        #expect(env.coordinator.suppression)
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.leases.count == 1)
        #expect(env.driver.kinds == ["acquire", "release"])

        // refresh keeps suppression (does not wake up again)
        env.coordinator.refreshAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        #expect(env.coordinator.suppression)
        #expect(!env.coordinator.isActive)

        // next explicit begin clears suppression
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        #expect(!env.coordinator.suppression)
        #expect(env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire", "release", "acquire"])
    }

    @Test func refreshWithoutLeaseCreatesOne() {
        let env = TestEnvironment()
        env.coordinator.refreshAgentLease(key: "codex:orphan", agent: "codex", pid: nil, pidStart: nil)
        #expect(env.coordinator.leases.count == 1)
        #expect(env.coordinator.isActive)
    }

    @Test func agentsDisabledClearsLeasesAndIgnoresNewEvents() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.box.settings.agentsEnabled = false
        env.coordinator.tick()
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire", "release"])

        env.coordinator.beginAgentLease(key: "codex:s2", agent: "codex", pid: 2, pidStart: 1)
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
    }

    // MARK: Purging

    @Test func deadPidReleasesLeaseSilently() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 999, pidStart: 42)
        #expect(env.coordinator.isActive)
        env.box.deadPids.insert(999)
        env.coordinator.tick()
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events.isEmpty)
        #expect(env.driver.kinds == ["acquire", "release"])
    }

    @Test func leaseWithoutPidExpiresAfterIdleTTL() {
        let env = TestEnvironment()
        env.box.settings.agentIdleTTL = 1800
        env.coordinator.beginAgentLease(key: "opencode:s1", agent: "opencode", pid: nil, pidStart: nil)
        env.clock.advance(1799)
        env.coordinator.tick()
        #expect(env.coordinator.isActive)
        env.clock.advance(2)
        env.coordinator.tick()
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events.isEmpty)
    }

    @Test func alivePidOutlivesIdleTTLButNotDoubleTTL() {
        let env = TestEnvironment()
        env.box.settings.agentIdleTTL = 1800
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 500, pidStart: 7)
        env.clock.advance(1801)
        env.coordinator.tick()
        #expect(env.coordinator.isActive, "alive pid must not expire at 1×TTL")

        env.clock.advance(1800) // total 3601s >= max(2×1800, 600)
        env.coordinator.tick()
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events.isEmpty)
    }

    @Test func refreshResetsIdleTimeoutForLeaseWithoutPid() {
        let env = TestEnvironment()
        env.box.settings.agentIdleTTL = 1800
        env.coordinator.beginAgentLease(key: "opencode:s1", agent: "opencode", pid: nil, pidStart: nil)
        env.clock.advance(1500)
        env.coordinator.refreshAgentLease(key: "opencode:s1", agent: "opencode", pid: nil, pidStart: nil)
        env.clock.advance(1500)
        env.coordinator.tick()
        #expect(env.coordinator.isActive)
    }

    @Test func hardCapReleasesAndNotifies() {
        let env = TestEnvironment()
        env.box.settings.agentMaxLease = 100
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 500, pidStart: 1)
        env.clock.advance(101)
        env.coordinator.tick()
        #expect(env.coordinator.leases.isEmpty)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events == [.agentRetentionLimit(agent: "codex")])
    }

    // MARK: Battery guard

    @Test func batteryGuardStopsManualAndLatchesUntilPowerRestored() {
        let env = TestEnvironment()
        env.box.settings.batteryGuardEnabled = true
        env.box.settings.batteryGuardThreshold = 20
        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 80)
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(env.coordinator.isActive)

        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 15)
        env.coordinator.tick()
        #expect(env.coordinator.batteryPaused)
        #expect(env.coordinator.manual == nil)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events == [.batteryLow(15)])

        // Latch: repeated ticks while still low must not notify again.
        env.coordinator.tick()
        #expect(env.notifier.events == [.batteryLow(15)])

        // Starting manually while paused refuses and explains why.
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(env.coordinator.manual == nil)
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.lastError != nil)

        env.power.snapshot = PowerSnapshot(source: .ac, batteryPercent: 16)
        env.coordinator.powerChanged()
        #expect(!env.coordinator.batteryPaused)
        #expect(!env.coordinator.isActive)
    }

    @Test func batteryGuardRetainsAgentLeaseAndResumesWhenPluggedIn() {
        let env = TestEnvironment()
        env.box.settings.batteryGuardEnabled = true
        env.box.settings.batteryGuardThreshold = 20
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        #expect(env.coordinator.isActive)

        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 10)
        env.coordinator.tick()
        #expect(env.coordinator.batteryPaused)
        #expect(env.coordinator.hasAgentLeases)
        #expect(!env.coordinator.isActive)
        #expect(env.notifier.events == [.batteryLow(10)])

        env.power.snapshot = PowerSnapshot(source: .ac, batteryPercent: 11)
        env.coordinator.powerChanged()
        #expect(!env.coordinator.batteryPaused)
        #expect(env.coordinator.isActive)
        #expect(env.coordinator.appliedMode == .screenOn)
    }

    @Test func batteryGuardDisabledWhilePausedClearsLatch() {
        let env = TestEnvironment()
        env.box.settings.batteryGuardEnabled = true
        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 5)
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(env.coordinator.batteryPaused)
        env.box.settings.batteryGuardEnabled = false
        env.coordinator.tick()
        #expect(!env.coordinator.batteryPaused)

        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        #expect(env.coordinator.isActive)
    }

    @Test func manualStartClearsSuppression() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.stopAllManually()
        #expect(env.coordinator.suppression)

        env.coordinator.startManual(mode: .systemOnly, duration: .minutes(5))
        #expect(!env.coordinator.suppression)
        #expect(env.coordinator.isActive)
        #expect(env.coordinator.manual?.mode == .systemOnly)
    }

    @Test func willTerminateReleasesEverything() {
        let env = TestEnvironment()
        env.coordinator.startManual(mode: .screenOn, duration: .indefinite)
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.willTerminate()
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.manual == nil)
        #expect(env.coordinator.leases.isEmpty)
        #expect(env.driver.activeTokenCount == 0)
    }
}

@MainActor
struct AwakeCoordinatorReviewTests {
    @Test func batteryGuardDoesNotNotifyWhenNothingWasActive() {
        let env = TestEnvironment()
        env.box.settings.batteryGuardEnabled = true
        env.box.settings.batteryGuardThreshold = 20
        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 15)

        env.coordinator.tick()
        #expect(env.coordinator.batteryPaused)
        #expect(env.notifier.events.isEmpty, "nothing was being kept awake, so nothing should notify")
        #expect(env.driver.kinds.isEmpty)

        env.power.snapshot = PowerSnapshot(source: .ac, batteryPercent: 15)
        env.coordinator.powerChanged()
        #expect(!env.coordinator.batteryPaused)
    }

    @Test func batteryGuardSuppressedAgentOnlyStillDoesNotNotify() {
        let env = TestEnvironment()
        env.box.settings.batteryGuardEnabled = true
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.stopAllManually() // suppression -> no assertion held
        #expect(!env.coordinator.isActive)
        env.power.snapshot = PowerSnapshot(source: .battery, batteryPercent: 5)
        env.coordinator.tick()
        #expect(env.coordinator.batteryPaused)
        #expect(env.notifier.events.isEmpty)
    }

    @Test func suppressionClearsWhenLastLeaseEnds() {
        let env = TestEnvironment()
        env.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        env.coordinator.stopAllManually()
        #expect(env.coordinator.suppression)

        env.coordinator.endAgentLease(key: "codex:s1")
        #expect(!env.coordinator.suppression)
        #expect(!env.coordinator.isActive)
        #expect(env.coordinator.leases.isEmpty)

        // A fresh begin must acquire as usual.
        env.coordinator.beginAgentLease(key: "codex:s2", agent: "codex", pid: 2, pidStart: 1)
        #expect(env.coordinator.isActive)
        #expect(env.driver.kinds == ["acquire", "release", "acquire"])
    }

    @Test func suppressionClearsWhenLeasesArePurgedOrDisabled() {
        // Dead process purge clears the stale suppression flag as well.
        let dead = TestEnvironment()
        dead.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 999, pidStart: 1)
        dead.coordinator.stopAllManually()
        #expect(dead.coordinator.suppression)
        dead.box.deadPids.insert(999)
        dead.coordinator.tick()
        #expect(dead.coordinator.leases.isEmpty)
        #expect(!dead.coordinator.suppression)

        // Disabling agents clears both leases and suppression.
        let disabled = TestEnvironment()
        disabled.coordinator.beginAgentLease(key: "codex:s1", agent: "codex", pid: 1, pidStart: 1)
        disabled.coordinator.stopAllManually()
        disabled.box.settings.agentsEnabled = false
        disabled.coordinator.tick()
        #expect(disabled.coordinator.leases.isEmpty)
        #expect(!disabled.coordinator.suppression)
    }
}
