import AgentHookKit
import AppCore
import Foundation
import Testing
@testable import KeepAwakeFeature

@MainActor
private final class FakeDriver: AssertionDriving {
    var acquired: [AwakeMode] = []
    var released = 0
    var next: UInt32 = 1

    func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken {
        acquired.append(mode)
        let token = AssertionToken(id: next)
        next += 1
        return token
    }

    func release(_ token: AssertionToken) { released += 1 }
}

@MainActor
private final class FakePower: PowerSourceReading {
    var snapshot: PowerSnapshot = PowerSnapshot(source: .ac, batteryPercent: nil)
    var onChange: (() -> Void)?
}

@MainActor
private final class FakeNotifier: Notifying {
    func requestAuthorizationIfNeeded() {}
    func notify(_ event: AwakeNotification) {}
}

private final class FakeClock: Clock, @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
}

@MainActor
private final class TestStack {
    let driver = FakeDriver()
    let settings: SettingsStore
    let coordinator: AwakeCoordinator
    let controller: AwakeController
    let tool: KeepAwakeTool

    init() {
        let suite = "KeepAwakeFeatureTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsStore(defaults: defaults)
        self.settings = settings
        self.coordinator = AwakeCoordinator(
            driver: driver,
            power: FakePower(),
            clock: FakeClock(),
            notifier: FakeNotifier(),
            settings: { settings.snapshot }
        )
        self.controller = AwakeController(
            coordinator: coordinator,
            settings: settings,
            power: FakePower(),
            clock: FakeClock()
        )
        self.tool = KeepAwakeTool(controller: controller, settings: settings)
    }
}

@MainActor
struct KeepAwakeToolTests {
    @Test func metadata() {
        let stack = TestStack()
        #expect(stack.tool.id == "keep-awake")
        #expect(stack.tool.symbol == "cup.and.saucer.fill")
        #expect(stack.tool.status.isActive == false)
        #expect(stack.tool.popoverSize == AwakePanelView.contentSize)
    }

    @Test func codexLifecycleCreatesRefreshesAndReleasesLease() {
        let stack = TestStack()
        let begin = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 100
        ))
        #expect(begin.ok)
        #expect(begin.need == "acquire")
        #expect(begin.version == AppInfo.version)
        #expect(stack.coordinator.isActive)
        #expect(stack.coordinator.leases.first?.key == "codex:s1")
        #expect(stack.coordinator.leases.first?.pid == 100)

        let refresh = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "PreToolUse", session: "s1", pid: 100
        ))
        #expect(refresh.need == "refresh")
        #expect(stack.driver.acquired.count == 1)

        let end = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "Stop", session: "s1", pid: 100
        ))
        #expect(end.need == "release")
        #expect(!stack.coordinator.isActive)
        #expect(stack.driver.released == 1)
    }

    @Test func ignoredEventAndSessionStartSetting() {
        let stack = TestStack()
        let ignored = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "SessionStart", session: "s1"
        ))
        #expect(ignored.need == "none")
        #expect(stack.coordinator.leases.isEmpty)

        stack.settings.keepAwakeOnSessionStart = true
        let started = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "SessionStart", session: "s1"
        ))
        #expect(started.need == "acquire")
        #expect(stack.coordinator.isActive)
    }

    @Test func disabledAgentsAreIgnored() {
        let stack = TestStack()
        stack.settings.agentsEnabled = false
        let response = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 1
        ))
        #expect(response.ok)
        #expect(response.need == "none")
        #expect(stack.coordinator.leases.isEmpty)
    }

    @Test func sessionKeyFallbacksAndAgentNormalization() {
        let stack = TestStack()
        _ = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "pi", event: "agent_start", session: nil, pid: 321
        ))
        #expect(stack.coordinator.leases.first?.key == "pi:pid-321")

        _ = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "pi", event: "agent_start", session: "  ", pid: nil
        ))
        #expect(stack.coordinator.leases.contains { $0.key == "pi:default" })

        _ = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "Claude", event: "UserPromptSubmit", session: "c1", pid: 9
        ))
        #expect(stack.coordinator.leases.first { $0.key == "claude-code:c1" }?.agent == "claude-code")
    }

    @Test func invalidHookRequestIsRejected() {
        let stack = TestStack()
        let response = stack.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "codex"))
        #expect(!response.ok)
    }

    @Test func piAndOpenCodeEventNamesMapToLeases() {
        let pi = TestStack()
        #expect(pi.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "pi", event: "agent_start", pid: 5)).need == "acquire")
        #expect(pi.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "pi", event: "tool_execution_start", pid: 5)).need == "refresh")
        #expect(pi.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "pi", event: "agent_settled", pid: 5)).need == "release")
        #expect(!pi.coordinator.isActive)

        let oc = TestStack()
        #expect(oc.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "opencode", event: "session_busy", session: "ses_1", pid: 9)).need == "acquire")
        #expect(oc.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "opencode", event: "session_refresh", session: "ses_1", pid: 9)).need == "refresh")
        #expect(oc.tool.handleHookRequest(IPCRequest(op: "event", tool: "keep-awake", agent: "opencode", event: "session_idle", session: "ses_1", pid: 9)).need == "release")
        #expect(!oc.coordinator.isActive)
    }

    @Test func menuBarTitleReflectsAgentActivity() {
        let stack = TestStack()
        #expect(stack.tool.menuBarTitle == "")
        _ = stack.tool.handleHookRequest(IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 1
        ))
        #expect(stack.tool.menuBarTitle == "AI")
        stack.settings.showAgentBadge = false
        #expect(stack.tool.menuBarTitle == "")
        #expect(stack.tool.status.isActive)
    }
}
