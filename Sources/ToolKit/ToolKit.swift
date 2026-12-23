import AppCore
import SwiftUI

/// One-line status shown in the sidebar and used by the menu bar host.
@MainActor
public struct ToolStatusSummary: Equatable, Sendable {
    public var isActive: Bool
    public var text: String

    public init(isActive: Bool = false, text: String = "") {
        self.isActive = isActive
        self.text = text
    }
}

/// A tool is a self-contained feature hosted by the Agent Helper shell.
/// The shell owns the menu bar item, popover chrome, main window and settings
/// window; a tool only contributes its panels and metadata.
@MainActor
public protocol HelperTool: AnyObject, Identifiable {
    /// Stable identifier used in IPC (`--tool`), deep links and state restoration.
    var id: String { get }
    var name: String { get }
    /// SF Symbol shown in the sidebar, tool switcher and main window.
    var symbol: String { get }
    var summary: String { get }
    var status: ToolStatusSummary { get }
    /// Very short status used in the compact horizontal bar shown beside the Dock.
    var compactStatus: String { get }
    /// Optional short text shown in the menu bar (e.g. a countdown). First
    /// non-empty value across tools wins.
    var menuBarTitle: String { get }
    /// Preferred size of the tool's popover body (width is clamped to the shell width).
    var popoverSize: CGSize { get }

    /// Body shown inside the menu bar popover (shell renders the app header and
    /// the tool switcher above it). Must use `popoverSize` as its fixed frame.
    func makePopoverPanel() -> AnyView
    /// Detail pane in the main window.
    func makeMainView() -> AnyView
    /// Detail pane in the settings window.
    func makeSettingsView() -> AnyView

    func start()
    func stop()
}

public extension HelperTool {
    var compactStatus: String { status.text }
    var menuBarTitle: String { "" }
    func start() {}
    func stop() {}
    func makeSettingsView() -> AnyView { makeMainView() }
}

/// Ordered collection of tools known to the app.
@MainActor
public final class ToolRegistry {
    public let tools: [any HelperTool]

    public init(tools: [any HelperTool]) {
        self.tools = tools
    }

    public var first: (any HelperTool)? { tools.first }

    public func tool(id: String) -> (any HelperTool)? {
        tools.first { $0.id == id }
    }

    /// First non-empty menu bar title across all tools.
    public var menuBarTitle: String {
        for tool in tools {
            let title = tool.menuBarTitle
            if !title.isEmpty { return title }
        }
        return ""
    }

    public var hasActiveTool: Bool {
        tools.contains { $0.status.isActive }
    }
}

/// Shared selection state so the popover, main window sidebar and deep links
/// stay in sync on which tool is being viewed.
@MainActor
@Observable
public final class ToolSelection {
    public var selectedToolID: String

    public init(selectedToolID: String) {
        self.selectedToolID = selectedToolID
    }

    public func select(_ id: String) {
        selectedToolID = id
    }
}
