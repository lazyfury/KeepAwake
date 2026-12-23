import AgentHookKit
import Darwin
import Foundation

/// Runs the MCP server over stdio (newline-delimited JSON-RPC 2.0). Only
/// protocol messages go to stdout; never print logs there.
enum MCPServer {
    static func run() -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let handler = AgentHelperMCPHandler()
        while let line = readLine(strippingNewline: true) {
            if line.isEmpty { continue }
            guard let data = line.data(using: .utf8) else { continue }
            if let response = handler.handle(line: data) {
                FileHandle.standardOutput.write(response)
            }
        }
        return 0
    }
}
