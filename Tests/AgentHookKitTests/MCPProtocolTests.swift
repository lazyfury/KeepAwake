import AppCore
import Foundation
import Testing
@testable import AgentHookKit

private final class AskBox {
    var requests: [HumanHelpRequest] = []
    var result: HumanHelpClient.Result
    init(result: HumanHelpClient.Result) { self.result = result }
}

private func parse(_ data: Data?) -> [String: Any] {
    guard let data,
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return [:]
    }
    return object
}

private func send(_ handler: AgentHelperMCPHandler, _ object: [String: Any]) -> [String: Any] {
    let data = try! JSONSerialization.data(withJSONObject: object)
    return parse(handler.handle(line: data))
}

struct AgentHelperMCPHandlerTests {
    @Test func initializeAndToolsList() {
        let handler = AgentHelperMCPHandler { _ in
            HumanHelpClient.Result(status: HumanHelpStatus(id: "x", state: .completed))
        }
        let initResponse = send(handler, [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": [
                "protocolVersion": "2025-06-18",
                "clientInfo": ["name": "pi", "version": "1.0"],
            ],
        ])
        let initResult = initResponse["result"] as? [String: Any]
        #expect(initResponse["jsonrpc"] as? String == "2.0")
        #expect(initResult?["protocolVersion"] as? String == "2025-06-18")
        #expect((initResult?["serverInfo"] as? [String: Any])?["name"] as? String == CLIPaths.mcpServerName)

        let initializedData = try! JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "method": "notifications/initialized",
        ])
        #expect(handler.handle(line: initializedData) == nil)

        let list = send(handler, ["jsonrpc": "2.0", "id": "a", "method": "tools/list"])
        let tools = (list["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        #expect(tools?.count == 1)
        #expect(tools?.first?["name"] as? String == "ask_human")
        let schema = tools?.first?["inputSchema"] as? [String: Any]
        #expect((schema?["required"] as? [String]) == ["message"])

        let ping = send(handler, ["jsonrpc": "2.0", "id": 2, "method": "ping"])
        #expect(ping["result"] != nil)
    }

    @Test func toolsCallAskHumanBuildsRequestAndReturnsResult() {
        let box = AskBox(result: HumanHelpClient.Result(
            status: HumanHelpStatus(id: "req-1", state: .completed, note: "clicked it")
        ))
        let handler = AgentHelperMCPHandler { request in
            box.requests.append(request)
            return box.result
        }
        _ = send(handler, [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2024-11-05", "clientInfo": ["name": "Claude Code"]],
        ])
        let response = send(handler, [
            "jsonrpc": "2.0", "id": 7, "method": "tools/call",
            "params": [
                "name": "ask_human",
                "arguments": [
                    "message": "  Click the blue button  ",
                    "title": "Click test",
                    "steps": ["Look at the toolbar", "Click the blue button"],
                    "x": 640,
                    "y": 360,
                    "width": 120,
                    "height": 44,
                    "timeout_seconds": 120,
                ],
            ],
        ])
        #expect(box.requests.count == 1)
        let request = box.requests[0]
        #expect(request.message == "Click the blue button")
        #expect(request.title == "Click test")
        #expect(request.steps == ["Look at the toolbar", "Click the blue button"])
        #expect(request.anchor == HumanHelpAnchor(x: 640, y: 360, width: 120, height: 44))
        #expect(request.timeout == 120)
        #expect(request.agent == "Claude Code")

        let id = response["id"] as? Int
        #expect(id == 7)
        let result = response["result"] as? [String: Any]
        #expect(result?["isError"] as? Bool == false)
        let content = result?["content"] as? [[String: Any]]
        let text = content?.first?["text"] as? String
        #expect(text?.contains("\"status\":\"completed\"") == true)
        #expect(text?.contains("\"human_note\":\"clicked it\"") == true)
        #expect(text?.contains("\"request_id\":\"req-1\"") == true)
        let structured = result?["structuredContent"] as? [String: Any]
        #expect(structured?["status"] as? String == "completed")
        #expect(structured?["human_note"] as? String == "clicked it")
    }

    @Test func toolsCallErrorsAndCancellation() {
        let box = AskBox(result: HumanHelpClient.Result(error: "Agent Helper app is not reachable"))
        let handler = AgentHelperMCPHandler { request in
            box.requests.append(request)
            return box.result
        }
        _ = send(handler, [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2024-11-05"],
        ])

        let missing = send(handler, [
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "ask_human", "arguments": ["message": "  "]],
        ])
        let missingResult = missing["result"] as? [String: Any]
        #expect(missingResult?["isError"] as? Bool == true)
        #expect(box.requests.isEmpty)

        let unknown = send(handler, [
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "other", "arguments": [:]],
        ])
        let error = unknown["error"] as? [String: Any]
        #expect(error?["code"] as? Int == -32602)

        let unreachable = send(handler, [
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": ["name": "ask_human", "arguments": ["message": "Do it"]],
        ])
        let unreachableResult = unreachable["result"] as? [String: Any]
        #expect(unreachableResult?["isError"] as? Bool == true)
        #expect(box.requests.count == 1)
        #expect(box.requests[0].agent == "mcp")

        let parseError = handler.handle(line: Data("not json".utf8))
        let parsedError = parse(parseError)
        #expect((parsedError["error"] as? [String: Any])?["code"] as? Int == -32700)

        let unknownMethod = send(handler, ["jsonrpc": "2.0", "id": 9, "method": "resources/list"])
        #expect((unknownMethod["error"] as? [String: Any])?["code"] as? Int == -32601)
    }
}

struct HumanHelpIPCEncodingTests {
    @Test func humanFieldsRoundTrip() throws {
        let request = IPCRequest(
            op: "human",
            tool: "human",
            action: "request",
            humanRequest: HumanHelpRequest(
                title: "Test",
                message: "Click here",
                steps: ["one"],
                anchor: HumanHelpAnchor(x: 10, y: 20, width: 30, height: 40),
                timeout: 30
            )
        )
        let line = try IPCCodec.encodeLine(request)
        let decoded = IPCCodec.decode(IPCRequest.self, from: line)
        #expect(decoded == request)

        let response = IPCResponse(
            ok: true,
            version: AppInfo.version,
            humanHelp: HumanHelpStatus(id: "abc", state: .pending, request: request.humanRequest, createdAt: 123)
        )
        let responseLine = try IPCCodec.encodeLine(response)
        #expect(IPCCodec.decode(IPCResponse.self, from: responseLine) == response)
    }

    @Test func humanStatusDecodesWithoutOptionalFields() throws {
        let json = Data("{\"id\":\"x\",\"state\":\"timedOut\"}".utf8)
        let status = try JSONDecoder().decode(HumanHelpStatus.self, from: json)
        #expect(status.id == "x")
        #expect(status.state == .timedOut)
        #expect(status.createdAt == 0)
        #expect(status.request == nil)
    }
}
