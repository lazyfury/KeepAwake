import AgentHookKit
import AppCore
import Foundation
import Testing
@testable import IntegrationKit

@MainActor
private final class FakeDriver: AssertionDriving {
    var acquired: [AwakeMode] = []
    var released = 0
    var next: UInt32 = 1
    var activity = 0

    func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken {
        acquired.append(mode)
        let token = AssertionToken(id: next)
        next += 1
        return token
    }

    func release(_ token: AssertionToken) { released += 1 }
    func declareUserActivity() { activity += 1 }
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
    var now = Date(timeIntervalSince1970: 1_000_000)
}

@MainActor
private final class TestStack {
    let driver = FakeDriver()
    let settings: SettingsStore
    let coordinator: AwakeCoordinator
    let service: AgentIntegrationService
    let socketURL: URL

    init() {
        let suite = "KeepAwakeIntegrationTests-\(UUID().uuidString)"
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
        self.socketURL = URL(fileURLWithPath: "/tmp/ka-it-\(UUID().uuidString.prefix(8)).sock")
        self.service = AgentIntegrationService(coordinator: coordinator, settings: settings, socketURL: socketURL)
    }
}

@MainActor
struct AgentIntegrationServiceTests {
    @Test func pingReturnsVersion() {
        let stack = TestStack()
        let response = stack.service.handle(IPCRequest.ping())
        #expect(response.ok)
        #expect(response.version == AppInfo.version)
    }

    @Test func showRequestInvokesCallback() {
        let stack = TestStack()
        var calls = 0
        stack.service.onShowRequested = { calls += 1 }
        let response = stack.service.handle(IPCRequest(op: "show"))
        #expect(response.ok)
        #expect(calls == 1)
        #expect(response.version == AppInfo.version)
    }

    @Test func badRequestAndVersionAreRejected() {
        let stack = TestStack()
        #expect(!stack.service.handle(IPCRequest(op: "event")).ok)
        #expect(!stack.service.handle(IPCRequest(op: "dance")).ok)
        #expect(!stack.service.handle(IPCRequest(v: 2, op: "ping")).ok)
    }

    @Test func codexLifecycleTranslatesToLeases() {
        let stack = TestStack()
        let begin = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 100))
        #expect(begin.ok)
        #expect(begin.need == "acquire")
        #expect(stack.coordinator.isActive)
        #expect(stack.coordinator.leases.first?.key == "codex:s1")
        #expect(stack.coordinator.leases.first?.pid == 100)

        let refresh = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "PreToolUse", session: "s1", pid: 100))
        #expect(refresh.need == "refresh")
        #expect(stack.driver.acquired.count == 1)

        let end = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "Stop", session: "s1", pid: 100))
        #expect(end.need == "release")
        #expect(!stack.coordinator.isActive)
        #expect(stack.driver.released == 1)
    }

    @Test func ignoredEventDoesNotCreateLease() {
        let stack = TestStack()
        let response = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "SessionStart", session: "s1", pid: 100))
        #expect(response.ok)
        #expect(response.need == "none")
        #expect(stack.coordinator.leases.isEmpty)
        #expect(!stack.coordinator.isActive)
    }

    @Test func keepAwakeOnSessionStartSettingIsHonoured() {
        let stack = TestStack()
        stack.settings.keepAwakeOnSessionStart = true
        let response = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "SessionStart", session: "s1", pid: 100))
        #expect(response.need == "acquire")
        #expect(stack.coordinator.isActive)
    }

    @Test func disabledAgentsIgnoreEverything() {
        let stack = TestStack()
        stack.settings.agentsEnabled = false
        let response = stack.service.handle(IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 100))
        #expect(response.ok)
        #expect(response.need == "none")
        #expect(stack.coordinator.leases.isEmpty)
    }

    @Test func sessionKeyFallsBackToPidThenDefault() {
        let stack = TestStack()
        _ = stack.service.handle(IPCRequest(op: "event", agent: "pi", event: "agent_start", session: nil, pid: 321))
        #expect(stack.coordinator.leases.first?.key == "pi:pid-321")

        _ = stack.service.handle(IPCRequest(op: "event", agent: "pi", event: "agent_start", session: "  ", pid: nil))
        #expect(stack.coordinator.leases.contains { $0.key == "pi:default" })
    }

    @Test func agentNameIsNormalized() {
        let stack = TestStack()
        _ = stack.service.handle(IPCRequest(op: "event", agent: "Claude", event: "UserPromptSubmit", session: "c1", pid: 9))
        #expect(stack.coordinator.leases.first?.agent == "claude-code")
        #expect(stack.coordinator.leases.first?.key == "claude-code:c1")
    }
}

@MainActor
struct AgentLeaseServerTests {
    @Test func socketServerDeliversRequestsToHandler() async throws {
        let path = "/tmp/ka-srv-\(UUID().uuidString.prefix(8)).sock"
        let server = AgentLeaseServer(socketURL: URL(fileURLWithPath: path)) { request in
            IPCResponse(ok: true, need: request.event == "Stop" ? "release" : "acquire", version: request.agent)
        }
        try server.start()
        defer { server.stop() }
        #expect(server.isRunning)

        let request = IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "s1")
        let result = await Task.detached {
            HookClient.send(request, to: URL(fileURLWithPath: path), timeoutMs: 2000)
        }.value
        #expect(result.response?.ok == true)
        #expect(result.response?.need == "acquire")
        #expect(result.response?.version == "codex")
    }

    @Test func endToEndHookEventKeepsAwake() async throws {
        let stack = TestStack()
        stack.service.start()
        defer { stack.service.stop() }
        #expect(stack.service.isListening)

        let begin = IPCRequest(op: "event", agent: "codex", event: "UserPromptSubmit", session: "socket-s1", pid: 77)
        let client = Task.detached {
            HookClient.send(begin, to: URL(fileURLWithPath: stack.socketURL.path), timeoutMs: 2000)
        }
        let beginResult = await client.value
        #expect(beginResult.response?.ok == true)
        #expect(beginResult.response?.need == "acquire")
        #expect(stack.coordinator.isActive)
        #expect(stack.coordinator.leases.first?.key == "codex:socket-s1")

        let end = IPCRequest(op: "event", agent: "codex", event: "Stop", session: "socket-s1", pid: 77)
        let endResult = await Task.detached {
            HookClient.send(end, to: URL(fileURLWithPath: stack.socketURL.path), timeoutMs: 2000)
        }.value
        #expect(endResult.response?.need == "release")
        #expect(!stack.coordinator.isActive)
    }

    @Test func secondServerOnSameSocketIsRejected() throws {
        let path = "/tmp/ka-srv-dup-\(UUID().uuidString.prefix(8)).sock"
        let url = URL(fileURLWithPath: path)
        let first = AgentLeaseServer(socketURL: url) { _ in IPCResponse(ok: true) }
        try first.start()
        defer { first.stop() }
        let second = AgentLeaseServer(socketURL: url) { _ in IPCResponse(ok: true) }
        #expect(throws: AgentLeaseServer.ServerError.alreadyRunning) {
            try second.start()
        }
    }
}

@MainActor
struct InstanceDetectionTests {
    @Test func secondServiceDetectsRunningInstance() {
        let stack = TestStack()
        stack.service.start()
        defer { stack.service.stop() }
        #expect(stack.service.isListening)
        #expect(!stack.service.anotherInstanceRunning)

        let second = AgentIntegrationService(
            coordinator: stack.coordinator,
            settings: stack.settings,
            socketURL: stack.socketURL
        )
        second.start()
        #expect(second.anotherInstanceRunning)
        #expect(!second.isListening)
        #expect(second.serverError != nil)
        second.stop()
        #expect(stack.service.isListening, "the original instance must keep listening")
    }
}
