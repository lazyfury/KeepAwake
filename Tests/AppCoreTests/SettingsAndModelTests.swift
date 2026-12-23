import Foundation
import Testing
@testable import AppCore

@MainActor
struct SettingsStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "KeepAwakeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func defaultsOnEmptyStore() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        #expect(store.defaultMode == .screenOn)
        #expect(store.defaultDuration == .indefinite)
        #expect(store.batteryGuardEnabled == false)
        #expect(store.batteryGuardThreshold == 20)
        #expect(store.notifyOnAutoStop == true)
        #expect(store.showCountdownInMenuBar == true)
        #expect(store.hideMenuBarIcon == false)
        #expect(store.floatingWidgetEnabled == true)
        #expect(store.floatingPosition == .dockRight)
        #expect(store.floatingFreeX == 0)
        #expect(store.floatingFreeY == 0)
        #expect(store.agentsEnabled == true)
        #expect(store.agentMode == .screenOn)
        #expect(store.agentIdleTTL == 1800)
        #expect(store.agentMaxLease == 43200)
        #expect(store.showAgentBadge == true)
        #expect(store.keepAwakeOnSessionStart == false)
    }

    @Test func valuesPersistAcrossStoreInstances() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let first = SettingsStore(defaults: defaults)
        first.defaultMode = .systemOnly
        first.defaultDuration = .minutes(45)
        first.batteryGuardEnabled = true
        first.batteryGuardThreshold = 30
        first.notifyOnAutoStop = false
        first.showCountdownInMenuBar = false
        first.hideMenuBarIcon = true
        first.floatingWidgetEnabled = false
        first.floatingPosition = .left
        first.floatingFreeX = 42
        first.floatingFreeY = 99
        first.agentsEnabled = false
        first.agentMode = .systemOnly
        first.agentIdleTTL = 900
        first.agentMaxLease = 3600
        first.showAgentBadge = false
        first.keepAwakeOnSessionStart = true

        let second = SettingsStore(defaults: defaults)
        #expect(second.defaultMode == .systemOnly)
        #expect(second.defaultDuration == .minutes(45))
        #expect(second.batteryGuardEnabled == true)
        #expect(second.batteryGuardThreshold == 30)
        #expect(second.notifyOnAutoStop == false)
        #expect(second.showCountdownInMenuBar == false)
        #expect(second.hideMenuBarIcon == true)
        #expect(second.floatingWidgetEnabled == false)
        #expect(second.floatingPosition == .left)
        #expect(second.floatingFreeX == 42)
        #expect(second.floatingFreeY == 99)
        #expect(second.agentsEnabled == false)
        #expect(second.agentMode == .systemOnly)
        #expect(second.agentIdleTTL == 900)
        #expect(second.agentMaxLease == 3600)
        #expect(second.showAgentBadge == false)
        #expect(second.keepAwakeOnSessionStart == true)
        #expect(second.snapshot.defaultMode == .systemOnly)
        #expect(second.snapshot.agentIdleTTL == 900)
    }

    @Test func legacyDefaultsAreMigratedOnce() {
        let legacyName = "AgentHelperLegacy-\(UUID().uuidString)"
        let newName = "AgentHelperNew-\(UUID().uuidString)"
        let legacy = UserDefaults(suiteName: legacyName)!
        let fresh = UserDefaults(suiteName: newName)!
        defer {
            legacy.removePersistentDomain(forName: legacyName)
            fresh.removePersistentDomain(forName: newName)
        }
        legacy.set(AwakeMode.systemOnly.rawValue, forKey: SettingsStore.Keys.defaultMode)
        legacy.set(1800, forKey: SettingsStore.Keys.defaultDuration)
        legacy.set(true, forKey: SettingsStore.Keys.batteryGuardEnabled)
        legacy.set(true, forKey: SettingsStore.Keys.hideMenuBarIcon)

        SettingsStore.migrateLegacyDefaultsIfNeeded(to: fresh, from: legacyName)
        let migrated = SettingsStore(defaults: fresh)
        #expect(migrated.defaultMode == .systemOnly)
        #expect(migrated.defaultDuration == .minutes(30))
        #expect(migrated.batteryGuardEnabled == true)
        #expect(migrated.hideMenuBarIcon == true)

        // Existing values in the new domain are never overwritten.
        migrated.defaultMode = .screenOn
        legacy.set(AwakeMode.systemOnly.rawValue, forKey: SettingsStore.Keys.defaultMode)
        SettingsStore.migrateLegacyDefaultsIfNeeded(to: fresh, from: legacyName)
        #expect(SettingsStore(defaults: fresh).defaultMode == .screenOn)
    }

    @Test func invalidRawValuesFallBackToDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("bogus", forKey: SettingsStore.Keys.defaultMode)
        defaults.set("bogus", forKey: SettingsStore.Keys.agentMode)
        defaults.set(0, forKey: SettingsStore.Keys.defaultDuration)
        defaults.set("bogus", forKey: SettingsStore.Keys.floatingPosition)
        let store = SettingsStore(defaults: defaults)
        #expect(store.defaultMode == .screenOn)
        #expect(store.agentMode == .screenOn)
        #expect(store.defaultDuration == .indefinite)
        #expect(store.floatingPosition == .dockRight)
    }

    @Test func numericSettingsAreClamped() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.batteryGuardThreshold = 500
        #expect(store.batteryGuardThreshold == 90)
        store.batteryGuardThreshold = 1
        #expect(store.batteryGuardThreshold == 5)
        store.agentIdleTTL = 10
        #expect(store.agentIdleTTL == 300)
        store.agentIdleTTL = 99_999
        #expect(store.agentIdleTTL == 7200)
    }
}

struct ModelTests {
    @Test func awakeSessionRemainingAndExpiry() {
        let start = Date(timeIntervalSince1970: 1000)
        let indefinite = AwakeSession(mode: .screenOn, startedAt: start, end: .indefinite)
        #expect(indefinite.remaining(now: start.addingTimeInterval(500)) == nil)
        #expect(!indefinite.isExpired(now: start.addingTimeInterval(999_999)))

        let timed = AwakeSession(mode: .systemOnly, startedAt: start, end: .at(start.addingTimeInterval(60)))
        #expect(timed.remaining(now: start) == 60)
        #expect(timed.remaining(now: start.addingTimeInterval(30)) == 30)
        #expect(timed.remaining(now: start.addingTimeInterval(90)) == 0)
        #expect(!timed.isExpired(now: start.addingTimeInterval(59.9)))
        #expect(timed.isExpired(now: start.addingTimeInterval(60)))
    }

    @Test func durationFormatting() {
        #expect(DurationFormat.menuBar(3552) == "59:12")
        #expect(DurationFormat.menuBar(4320) == "1:12")
        #expect(DurationFormat.menuBar(0.2) == "0:01")
        #expect(DurationFormat.full(3552) == "59:12")
        #expect(DurationFormat.full(4320) == "1:12:00")
        #expect(DurationFormat.full(61) == "1:01")
    }

    @Test func durationOptionChipTitles() {
        #expect(DurationOption.indefinite.chipTitle == "∞")
        #expect(DurationOption.minutes(15).chipTitle == "15m")
        #expect(DurationOption.minutes(60).chipTitle == "1h")
        #expect(DurationOption.minutes(120).chipTitle == "2h")
        #expect(DurationOption.minutes(90).chipTitle == "90m")
        #expect(DurationOption.indefinite.seconds == nil)
        #expect(DurationOption.minutes(15).seconds == 900)
        #expect(DurationOption.presets == [.indefinite, .minutes(15), .minutes(30), .minutes(60), .minutes(120)])
    }

    @Test func strongestMode() {
        #expect(AwakeMode.strongest(nil, nil) == nil)
        #expect(AwakeMode.strongest(.systemOnly, nil) == .systemOnly)
        #expect(AwakeMode.strongest(.screenOn, .systemOnly) == .screenOn)
        #expect(AwakeMode.strongest(.systemOnly, .screenOn) == .screenOn)
    }
}

struct AgentLeaseStoreTests {
    private let t0 = Date(timeIntervalSince1970: 10_000)

    @Test func beginRefreshEnd() {
        var store = AgentLeaseStore()
        store.begin(key: "codex:a", agent: "codex", pid: 10, pidStart: 5, now: t0)
        #expect(store.leases.count == 1)
        #expect(store.lease(for: "codex:a")?.lastEventAt == t0)

        store.refresh(key: "codex:a", agent: "codex", pid: nil, pidStart: nil, now: t0.addingTimeInterval(30))
        #expect(store.lease(for: "codex:a")?.lastEventAt == t0.addingTimeInterval(30))
        #expect(store.lease(for: "codex:a")?.pid == 10)
        #expect(store.lease(for: "codex:a")?.acquiredAt == t0)

        store.refresh(key: "codex:missing", agent: "codex", pid: nil, pidStart: nil, now: t0)
        #expect(store.leases.count == 2, "refresh on a missing key must create the lease")

        store.end(key: "codex:a")
        store.end(key: "codex:does-not-exist")
        #expect(store.leases.count == 1)
    }

    @Test func purgePassesPidStartTimeToLivenessCheck() {
        var store = AgentLeaseStore()
        store.begin(key: "codex:a", agent: "codex", pid: 42, pidStart: 777, now: t0)
        var seen: [(Int32, UInt64?)] = []
        let outcome = store.purge(now: t0.addingTimeInterval(5), idleTTL: 60, maxLeaseDuration: 3600) { pid, start in
            seen.append((pid, start))
            return true
        }
        #expect(outcome.removedKeys.isEmpty)
        #expect(seen.count == 1)
        #expect(seen.first?.0 == 42)
        #expect(seen.first?.1 == 777)
    }

    @Test func purgeRemovesDeadProcessesOnly() {
        var store = AgentLeaseStore()
        store.begin(key: "codex:a", agent: "codex", pid: 42, pidStart: 1, now: t0)
        store.begin(key: "codex:b", agent: "codex", pid: 43, pidStart: 1, now: t0)
        let outcome = store.purge(now: t0.addingTimeInterval(5), idleTTL: 60, maxLeaseDuration: 3600) { pid, _ in
            pid != 42
        }
        #expect(outcome.removedKeys == ["codex:a"])
        #expect(store.leases.keys.sorted() == ["codex:b"])
    }
}
