import Foundation
import Observation

/// The single owner of keep-awake state: merges the manual session with agent
/// leases, latches battery protection and suppression, and keeps exactly one
/// IOKit assertion (or none) in sync with the desired demand.
@MainActor
@Observable
public final class AwakeCoordinator {
    // MARK: Observable state

    public private(set) var manual: AwakeSession?
    /// The duration option the current manual session was started with (UI highlight).
    public private(set) var manualDurationOption: DurationOption = .indefinite
    public private(set) var leaseStore = AgentLeaseStore()
    /// The mode of the assertion currently held, or nil when nothing is held.
    public private(set) var appliedMode: AwakeMode?
    public private(set) var lastError: String?
    /// User stopped everything manually while agents were still running;
    /// cleared by the next agent `begin` event or an explicit manual start.
    public private(set) var suppression = false
    /// Battery guard latched because the battery is at/below the threshold.
    /// Stays latched until power is restored / battery recovers.
    public private(set) var batteryPaused = false

    // MARK: Dependencies

    @ObservationIgnored private let driver: AssertionDriving
    @ObservationIgnored private let power: PowerSourceReading
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private let notifier: Notifying
    @ObservationIgnored private let settings: @MainActor () -> Settings
    @ObservationIgnored private let isProcessAlive: @MainActor (Int32, UInt64?) -> Bool
    @ObservationIgnored private var appliedToken: AssertionToken?

    public init(
        driver: AssertionDriving,
        power: PowerSourceReading,
        clock: Clock,
        notifier: Notifying,
        settings: @escaping @MainActor () -> Settings,
        isProcessAlive: @escaping @MainActor (Int32, UInt64?) -> Bool = { _, _ in true }
    ) {
        self.driver = driver
        self.power = power
        self.clock = clock
        self.notifier = notifier
        self.settings = settings
        self.isProcessAlive = isProcessAlive
    }

    // MARK: Derived state

    public var isActive: Bool { appliedMode != nil }
    public var leases: [AgentLeaseState] { leaseStore.sorted }
    public var hasAgentLeases: Bool { !leaseStore.leases.isEmpty }

    public var agentNames: [String] {
        Array(Set(leaseStore.leases.values.map(\.agent))).sorted()
    }

    /// The strongest mode currently demanded by any active source (ignoring
    /// suppression / battery latch). Used to keep the popover picker stable.
    public var demandedMode: AwakeMode? {
        let s = settings()
        var mode: AwakeMode?
        if let manual { mode = AwakeMode.strongest(mode, manual.mode) }
        if !leaseStore.leases.isEmpty { mode = AwakeMode.strongest(mode, s.agentMode) }
        return mode
    }

    private struct Demand {
        var mode: AwakeMode
        var reason: String
    }

    private func desiredDemand() -> Demand? {
        if batteryPaused || suppression { return nil }
        let s = settings()
        var mode: AwakeMode?
        var parts: [String] = []
        if let manual {
            mode = AwakeMode.strongest(mode, manual.mode)
            parts.append("manual")
        }
        if s.agentsEnabled && !leaseStore.leases.isEmpty {
            mode = AwakeMode.strongest(mode, s.agentMode)
            parts.append("agent(" + agentNames.joined(separator: ",") + ")")
        }
        guard let mode else { return nil }
        return Demand(mode: mode, reason: "Agent Helper: " + parts.joined(separator: "+"))
    }

    // MARK: Reconcile

    private func reconcile() {
        guard let demand = desiredDemand() else {
            releaseAssertion()
            lastError = nil
            return
        }
        if appliedToken != nil, appliedMode == demand.mode {
            lastError = nil
            return
        }
        do {
            let token = try driver.acquire(mode: demand.mode, reason: demand.reason)
            let old = appliedToken
            appliedToken = token
            appliedMode = demand.mode
            if let old { driver.release(old) }
            driver.declareUserActivity()
            lastError = nil
        } catch {
            lastError = L10n.t("Could not prevent sleep.")
            if appliedToken == nil { appliedMode = nil }
        }
    }

    private func releaseAssertion() {
        if let token = appliedToken {
            driver.release(token)
            appliedToken = nil
            driver.releaseUserActivity()
        }
        appliedMode = nil
    }

    // MARK: Manual session

    public func startManual(mode: AwakeMode, duration: DurationOption) {
        let now = clock.now
        suppression = false
        evaluateBatteryGuard(notify: false)
        if batteryPaused {
            lastError = L10n.t("Battery is low. Keeping awake is paused.")
            return
        }
        notifier.requestAuthorizationIfNeeded()
        let end: SessionEnd = duration.seconds.map { .at(now.addingTimeInterval(max(1, $0))) } ?? .indefinite
        manual = AwakeSession(mode: mode, startedAt: now, end: end)
        manualDurationOption = duration
        reconcile()
        if appliedToken == nil, lastError != nil {
            let error = lastError
            manual = nil
            manualDurationOption = .indefinite
            reconcile()
            lastError = error
        }
    }

    /// Toggle-off: stops the manual session and, if agents are still active,
    /// suppresses them until the next agent `begin` event.
    public func stopAllManually() {
        manual = nil
        if !leaseStore.leases.isEmpty { suppression = true }
        reconcile()
    }

    public func setManualMode(_ mode: AwakeMode) {
        guard let current = manual else { return }
        manual = AwakeSession(mode: mode, startedAt: current.startedAt, end: current.end)
        reconcile()
        if lastError != nil {
            let error = lastError
            manual = current
            reconcile()
            lastError = error
        }
    }

    public func setManualDuration(_ duration: DurationOption) {
        guard let current = manual else { return }
        let now = clock.now
        let end: SessionEnd = duration.seconds.map { .at(now.addingTimeInterval(max(1, $0))) } ?? .indefinite
        manual = AwakeSession(mode: current.mode, startedAt: current.startedAt, end: end)
        manualDurationOption = duration
    }

    // MARK: Agent leases

    public func beginAgentLease(key: String, agent: String, pid: Int32?, pidStart: UInt64?, now: Date? = nil) {
        guard settings().agentsEnabled else { return }
        suppression = false
        notifier.requestAuthorizationIfNeeded()
        leaseStore.begin(key: key, agent: agent, pid: pid, pidStart: pidStart, now: now ?? clock.now)
        reconcile()
    }

    public func refreshAgentLease(key: String, agent: String, pid: Int32?, pidStart: UInt64?, now: Date? = nil) {
        guard settings().agentsEnabled else { return }
        let t = now ?? clock.now
        if leaseStore.lease(for: key) != nil {
            leaseStore.refresh(key: key, agent: agent, pid: pid, pidStart: pidStart, now: t)
        } else {
            // A refresh without a known lease is treated as a begin, but does
            // not clear a user suppression (only an explicit begin does).
            leaseStore.begin(key: key, agent: agent, pid: pid, pidStart: pidStart, now: t)
        }
        reconcile()
    }

    public func endAgentLease(key: String) {
        guard leaseStore.lease(for: key) != nil else { return }
        leaseStore.end(key: key)
        // Once nothing is left to suppress, return to a clean idle state so the
        // UI does not keep claiming that agents are still running.
        if leaseStore.isEmpty { suppression = false }
        reconcile()
    }

    // MARK: Periodic tick

    public func tick(now: Date? = nil) {
        let t = now ?? clock.now
        let s = settings()

        if let m = manual, m.isExpired(now: t) {
            manual = nil
            manualDurationOption = .indefinite
            if s.notifyOnAutoStop { notifier.notify(.timerExpired) }
        }

        evaluateBatteryGuard(notify: s.notifyOnAutoStop)

        if !s.agentsEnabled && !leaseStore.isEmpty {
            leaseStore.removeAll()
        }

        let outcome = leaseStore.purge(
            now: t,
            idleTTL: s.agentIdleTTL,
            maxLeaseDuration: s.agentMaxLease,
            isProcessAlive: { [isProcessAlive] pid, start in isProcessAlive(pid, start) }
        )
        if let agent = outcome.retentionLimitAgents.first, s.notifyOnAutoStop {
            notifier.notify(.agentRetentionLimit(agent: agent))
        }
        if leaseStore.isEmpty && suppression {
            suppression = false
        }

        reconcile()
    }

    public func powerChanged() {
        tick()
    }

    public func willTerminate() {
        manual = nil
        manualDurationOption = .indefinite
        leaseStore.removeAll()
        releaseAssertion()
    }

    // MARK: Battery guard

    private func evaluateBatteryGuard(notify: Bool) {
        let s = settings()
        guard s.batteryGuardEnabled else {
            if batteryPaused { batteryPaused = false }
            return
        }
        let snap = power.snapshot
        let low = snap.source == .battery && (snap.batteryPercent ?? 100) <= s.batteryGuardThreshold
        if low {
            if !batteryPaused {
                let hadActiveAssertion = appliedToken != nil || manual != nil
                batteryPaused = true
                manual = nil
                manualDurationOption = .indefinite
                if notify && hadActiveAssertion {
                    notifier.notify(.batteryLow(snap.batteryPercent ?? 0))
                }
            }
        } else if batteryPaused {
            batteryPaused = false
        }
    }
}
