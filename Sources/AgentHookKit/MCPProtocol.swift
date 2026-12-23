import AppCore
import CoreFoundation
import Foundation

/// Minimal MCP (Model Context Protocol) stdio server handler exposing the
/// `ask_human` tool. Newline-delimited JSON-RPC 2.0 on stdin/stdout.
///
/// The handler is transport-independent so it can be unit-tested: feed it one
/// line and inspect the response line.
public final class AgentHelperMCPHandler {
    public typealias AskHandler = (HumanHelpRequest) -> HumanHelpClient.Result

    private let ask: AskHandler
    private var clientName: String?
    private var protocolVersion = "2024-11-05"

    public init(ask: @escaping AskHandler = { HumanHelpClient.ask($0) }) {
        self.ask = ask
    }

    public static let toolName = "ask_human"

    public static let toolDescription = """
    Ask the human for manual help — for example to click through a test flow, inspect a UI, verify a result, grant a permission, or do anything that needs hands or eyes on this Mac. \
    Agent Helper displays a floating instruction card near the target screen position (highlighting the target point or region) and waits until the human clicks Done or Cancel. \
    Always give concrete, actionable instructions in the human's language. \
    Pass x/y (and optionally width/height) in screen points with a top-left origin on the primary display to point at the exact location; divide screenshot pixel coordinates by 2 on Retina displays. \
    Returns JSON: {"status":"completed"|"cancelled"|"timedOut","request_id":"…","human_note":"…"}.
    """

    public static var toolInputSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "message": [
                    "type": "string",
                    "description": "What the human should do, written clearly in their language.",
                ],
                "title": [
                    "type": "string",
                    "description": "Optional short card title (defaults to a localized 'Help needed').",
                ],
                "steps": [
                    "type": "array",
                    "description": "Optional ordered steps shown as a numbered list on the card.",
                    "items": ["type": "string"],
                ],
                "x": [
                    "type": "number",
                    "description": "Target X in screen points, top-left origin of the primary display.",
                ],
                "y": [
                    "type": "number",
                    "description": "Target Y in screen points, top-left origin of the primary display.",
                ],
                "width": [
                    "type": "number",
                    "description": "Optional target region width in screen points (with x, y).",
                ],
                "height": [
                    "type": "number",
                    "description": "Optional target region height in screen points (with x, y).",
                ],
                "timeout_seconds": [
                    "type": "number",
                    "description": "How long to wait for the human (default 900, min 3, max 7200).",
                ],
            ],
            "required": ["message"],
        ]
    }

    /// Handles one JSON-RPC line. Returns the response line (with trailing
    /// newline), or `nil` for notifications / empty input.
    public func handle(line: Data) -> Data? {
        let trimmed = line.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: true).first ?? line
        guard !trimmed.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed)) as? [String: Any] else {
            return encodeError(id: NSNull(), code: -32700, message: "Parse error")
        }
        let hasID = !(object["id"] is NSNull) && object["id"] != nil
        let id = object["id"] ?? NSNull()
        guard let method = object["method"] as? String else {
            return hasID ? encodeError(id: id, code: -32600, message: "Invalid Request") : nil
        }
        let params = object["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? "2024-11-05"
            protocolVersion = requested
            if let clientInfo = params["clientInfo"] as? [String: Any],
               let name = clientInfo["name"] as? String, !name.isEmpty {
                clientName = String(name.prefix(64))
            }
            let result: [String: Any] = [
                "protocolVersion": requested,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": [
                    "name": CLIPaths.mcpServerName,
                    "version": AppInfo.version,
                ],
                "instructions": "Use ask_human when you need the human to click, verify, or test something on screen. Agent Helper shows a floating guidance card at the target location.",
            ]
            return encodeResult(id: id, result: result)

        case "notifications/initialized", "notifications/cancelled", "notifications/progress",
             "notifications/roots/list_changed":
            return nil

        case "ping":
            return hasID ? encodeResult(id: id, result: [:]) : nil

        case "tools/list":
            let tool: [String: Any] = [
                "name": Self.toolName,
                "description": Self.toolDescription,
                "inputSchema": Self.toolInputSchema,
            ]
            return encodeResult(id: id, result: ["tools": [tool]])

        case "tools/call":
            guard hasID else { return nil }
            return handleToolCall(id: id, params: params)

        default:
            guard hasID else { return nil }
            return encodeError(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func handleToolCall(id: Any, params: [String: Any]) -> Data? {
        guard let name = params["name"] as? String else {
            return encodeError(id: id, code: -32602, message: "Missing tool name")
        }
        guard name == Self.toolName else {
            return encodeError(id: id, code: -32602, message: "Unknown tool: \(name)")
        }
        let args = params["arguments"] as? [String: Any] ?? [:]
        guard let rawMessage = args["message"] as? String,
              !rawMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return encodeToolResult(id: id, text: "Error: 'message' is required.", isError: true)
        }

        var steps: [String] = []
        if let array = args["steps"] as? [Any] {
            steps = array.compactMap { $0 as? String }
        } else if let string = args["steps"] as? String {
            steps = string.split(whereSeparator: \.isNewline).map(String.init)
        }

        var anchor: HumanHelpAnchor?
        if let x = number(args["x"]), let y = number(args["y"]) {
            anchor = HumanHelpAnchor(
                x: x,
                y: y,
                width: number(args["width"]),
                height: number(args["height"])
            )
        }
        let request = HumanHelpRequest(
            title: args["title"] as? String,
            message: rawMessage,
            steps: steps,
            anchor: anchor,
            timeout: number(args["timeout_seconds"]),
            agent: clientName ?? (args["agent"] as? String) ?? "mcp"
        )
        guard let normalized = request.normalized() else {
            return encodeToolResult(id: id, text: "Error: 'message' is required.", isError: true)
        }

        let result = ask(normalized)
        if let status = result.status {
            var payload: [String: Any] = [
                "status": status.state.rawValue,
                "request_id": status.id,
            ]
            if let note = status.note, !note.isEmpty {
                payload["human_note"] = note
            }
            let text = jsonString(payload) ?? "{\"status\":\"\(status.state.rawValue)\"}"
            return encodeToolResult(id: id, text: text, isError: false, structured: payload)
        }
        return encodeToolResult(
            id: id,
            text: "Error: \(result.error ?? "Could not reach Agent Helper")",
            isError: true
        )
    }

    // MARK: Encoding

    private func encodeToolResult(
        id: Any,
        text: String,
        isError: Bool,
        structured: [String: Any]? = nil
    ) -> Data? {
        var result: [String: Any] = [
            "content": [["type": "text", "text": text]],
            "isError": isError,
        ]
        if let structured {
            result["structuredContent"] = structured
        }
        return encodeResult(id: id, result: result)
    }

    private func encodeResult(id: Any, result: [String: Any]) -> Data? {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func encodeError(id: Any, code: Int, message: String) -> Data? {
        encode([
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ])
    }

    private func encode(_ object: [String: Any]) -> Data? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        var line = data
        line.append(0x0A)
        return line
    }

    private func jsonString(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func number(_ value: Any?) -> Double? {
        guard let value else { return nil }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }
}
