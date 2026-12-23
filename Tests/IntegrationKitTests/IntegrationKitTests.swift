import AgentHookKit
import AppCore
import Foundation
import Testing
@testable import IntegrationKit

@MainActor
private final class RecordingHandler: AgentHookHandling {
    var requests: [IPCRequest] = []
    var response: IPCResponse

    init(response: IPCResponse = IPCResponse(ok: true, need: "acquire", version: "handler")) {
        self.response = response
    }

    func handleHookRequest(_ request: IPCRequest) -> IPCResponse {
        requests.append(request)
        return response
    }
}

@MainActor
private final class TestStack {
    let handler = RecordingHandler()
    let service: AgentIntegrationService
    let socketURL: URL

    init(registerHandler: Bool = true) {
        self.socketURL = URL(fileURLWithPath: "/tmp/ah-it-\(UUID().uuidString.prefix(8)).sock")
        self.service = AgentIntegrationService(socketURL: socketURL)
        if registerHandler {
            service.registerHandler(toolID: "keep-awake", handler: handler)
        }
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
        #expect(!stack.service.handle(IPCRequest(op: "event", tool: "keep-awake", agent: "codex")).ok)
        #expect(!stack.service.handle(IPCRequest(op: "dance")).ok)
        #expect(!stack.service.handle(IPCRequest(v: 2, op: "ping")).ok)
    }

    @Test func eventRoutesToToolHandler() {
        let stack = TestStack()
        let request = IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "s1", pid: 100
        )
        let response = stack.service.handle(request)
        #expect(response.ok)
        #expect(response.need == "acquire")
        #expect(response.version == "handler")
        #expect(stack.handler.requests == [request])
    }

    @Test func missingToolFallsBackToKeepAwake() {
        let stack = TestStack()
        let request = IPCRequest(op: "event", tool: nil, agent: "codex", event: "UserPromptSubmit", session: "s1")
        let response = stack.service.handle(request)
        #expect(response.need == "acquire")
        #expect(stack.handler.requests.count == 1)
        #expect(stack.handler.requests.first?.tool == nil)
    }

    @Test func unknownToolIsIgnoredWithoutCallingHandler() {
        let stack = TestStack()
        let request = IPCRequest(op: "event", tool: "future-tool", agent: "codex", event: "UserPromptSubmit", session: "s1")
        let response = stack.service.handle(request)
        #expect(response.ok)
        #expect(response.need == "none")
        #expect(stack.handler.requests.isEmpty)
    }

    @Test func eventWithoutRegisteredHandlerIsIgnored() {
        let stack = TestStack(registerHandler: false)
        let request = IPCRequest(op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit")
        let response = stack.service.handle(request)
        #expect(response.ok)
        #expect(response.need == "none")
    }

    @Test func humanRequestsRouteToHumanToolHandler() {
        let stack = TestStack()
        let humanHandler = RecordingHandler(
            response: IPCResponse(
                ok: true,
                version: AppInfo.version,
                humanHelp: HumanHelpStatus(id: "h1", state: .pending)
            )
        )
        stack.service.registerHandler(toolID: "human", handler: humanHandler)
        let request = IPCRequest(
            op: "human", tool: "human", action: "request",
            humanRequest: HumanHelpRequest(message: "Please click Continue")
        )
        let response = stack.service.handle(request)
        #expect(response.ok)
        #expect(response.humanHelp?.id == "h1")
        #expect(humanHandler.requests == [request])

        // Missing tool defaults to the human tool for `op == "human"`.
        let poll = IPCRequest(op: "human", action: "status", requestID: "h1")
        let polled = stack.service.handle(poll)
        #expect(polled.ok)
        #expect(humanHandler.requests.count == 2)
        #expect(humanHandler.requests.last == poll)
    }

    @Test func humanRequestWithoutHandlerFails() {
        let stack = TestStack(registerHandler: false)
        let response = stack.service.handle(IPCRequest(
            op: "human", action: "request", humanRequest: HumanHelpRequest(message: "hi")
        ))
        #expect(!response.ok)
        #expect(response.error != nil)
    }
}

@MainActor
struct AgentLeaseServerTests {
    @Test func socketServerDeliversRequestsToHandler() async throws {
        let path = "/tmp/ah-srv-\(UUID().uuidString.prefix(8)).sock"
        let server = AgentLeaseServer(socketURL: URL(fileURLWithPath: path)) { request in
            IPCResponse(ok: true, need: request.event == "Stop" ? "release" : "acquire", version: request.agent)
        }
        try server.start()
        defer { server.stop() }
        #expect(server.isRunning)

        let request = IPCRequest(op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "s1")
        let result = await Task.detached {
            HookClient.send(request, to: URL(fileURLWithPath: path), timeoutMs: 2000)
        }.value
        #expect(result.response?.ok == true)
        #expect(result.response?.need == "acquire")
        #expect(result.response?.version == "codex")
    }

    @Test func endToEndHookEventRoutesToHandler() async throws {
        let stack = TestStack()
        stack.handler.response = IPCResponse(ok: true, need: "acquire", version: AppInfo.version)
        stack.service.start()
        defer { stack.service.stop() }
        #expect(stack.service.isListening)

        let begin = IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "UserPromptSubmit", session: "socket-s1", pid: 77
        )
        let beginResult = await Task.detached {
            HookClient.send(begin, to: URL(fileURLWithPath: stack.socketURL.path), timeoutMs: 2000)
        }.value
        #expect(beginResult.response?.ok == true)
        #expect(beginResult.response?.need == "acquire")
        #expect(stack.handler.requests.count == 1)
        #expect(stack.handler.requests.first?.session == "socket-s1")

        let end = IPCRequest(
            op: "event", tool: "keep-awake", agent: "codex", event: "Stop", session: "socket-s1", pid: 77
        )
        stack.handler.response = IPCResponse(ok: true, need: "release", version: AppInfo.version)
        let endResult = await Task.detached {
            HookClient.send(end, to: URL(fileURLWithPath: stack.socketURL.path), timeoutMs: 2000)
        }.value
        #expect(endResult.response?.need == "release")
        #expect(stack.handler.requests.count == 2)
    }

    @Test func secondServerOnSameSocketIsRejected() throws {
        let path = "/tmp/ah-srv-dup-\(UUID().uuidString.prefix(8)).sock"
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

        let second = AgentIntegrationService(socketURL: stack.socketURL)
        second.start()
        #expect(second.anotherInstanceRunning)
        #expect(!second.isListening)
        #expect(second.serverError != nil)
        second.stop()
        #expect(stack.service.isListening, "the original instance must keep listening")
    }
}
