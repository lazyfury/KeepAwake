import AgentHookKit
import AgentsFeature
import AppCore
import KeepAwakeFeature
import SwiftUI
import ToolKit

/// Layout constants shared by SwiftUI shell views and NSPopover sizing.
@MainActor
enum ShellLayout {
    static let popoverWidth: CGFloat = 320
    static let popoverHeaderHeight: CGFloat = 38
    static let popoverSwitcherHeight: CGFloat = 34
    static let popoverDividerHeight: CGFloat = 1
    static let mainWindowSize = CGSize(width: 760, height: 600)
    static let settingsWindowSize = CGSize(width: 720, height: 560)

    static func popoverSize(for tool: (any HelperTool)?, toolCount: Int) -> CGSize {
        let switcher = toolCount > 1 ? popoverSwitcherHeight : 0
        let bodyWidth = tool?.popoverSize.width ?? popoverWidth
        let bodyHeight = tool?.popoverSize.height ?? 200
        return CGSize(
            width: max(popoverWidth, bodyWidth),
            height: popoverHeaderHeight + switcher + popoverDividerHeight + bodyHeight
        )
    }
}

// MARK: - Popover

struct PopoverRootView: View {
    let environment: AppEnvironment
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    private var selectedTool: (any HelperTool)? {
        environment.registry.tool(id: environment.selection.selectedToolID) ?? environment.registry.first
    }

    var body: some View {
        let tools = environment.registry.tools
        let tool = selectedTool
        VStack(spacing: 0) {
            header
                .frame(height: ShellLayout.popoverHeaderHeight)
            if tools.count > 1 {
                toolSwitcher(tools)
                    .frame(height: ShellLayout.popoverSwitcherHeight)
            }
            Divider()
            if let tool {
                tool.makePopoverPanel()
                    .frame(width: tool.popoverSize.width, height: tool.popoverSize.height)
            }
        }
        .frame(width: max(ShellLayout.popoverWidth, tool?.popoverSize.width ?? ShellLayout.popoverWidth))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tint)
            Text(AppInfo.appName)
                .font(.headline)
            Spacer()
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Settings"))
            .accessibilityLabel(L10n.t("Settings"))

            Button(action: onQuit) {
                Image(systemName: "power")
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Quit Agent Helper"))
            .accessibilityLabel(L10n.t("Quit Agent Helper"))
        }
        .padding(.horizontal, 14)
    }

    private func toolSwitcher(_ tools: [any HelperTool]) -> some View {
        HStack(spacing: 6) {
            ForEach(tools, id: \.id) { tool in
                let selected = tool.id == (selectedTool?.id ?? "")
                Button {
                    environment.selection.select(tool.id)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 11, weight: .medium))
                        Text(tool.name)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tool.summary)
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Main window

struct MainWindowRootView: View {
    let environment: AppEnvironment
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
                .background(Color.primary.opacity(0.03))
            Divider()
            ScrollView {
                Group {
                    if let tool = environment.registry.tool(id: environment.selection.selectedToolID) ?? environment.registry.first {
                        tool.makeMainView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: ShellLayout.mainWindowSize.width, height: ShellLayout.mainWindowSize.height)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(AppInfo.appName)
                        .font(.headline)
                    Text("v\(AppInfo.version)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Text(L10n.t("Tools"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)

            ForEach(environment.registry.tools, id: \.id) { tool in
                toolRow(tool)
            }

            Spacer()

            Divider()
                .padding(.horizontal, 10)
            sidebarButton(title: L10n.t("Settings…"), symbol: "gearshape", action: onOpenSettings)
            sidebarButton(title: L10n.t("Quit Agent Helper"), symbol: "power", action: onQuit)
        }
        .padding(.bottom, 8)
    }

    private func toolRow(_ tool: any HelperTool) -> some View {
        let selected = environment.selection.selectedToolID == tool.id
        return Button {
            environment.selection.select(tool.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 13))
                    .frame(width: 20)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.name)
                        .font(.callout.weight(selected ? .semibold : .regular))
                    Text(tool.status.text)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if tool.status.isActive {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .frame(width: 20)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.callout)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Settings window

struct SettingsRootView: View {
    let environment: AppEnvironment

    @State private var selectedID = "general"

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
                .background(Color.primary.opacity(0.03))
            Divider()
            ScrollView {
                detail
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: ShellLayout.settingsWindowSize.width, height: ShellLayout.settingsWindowSize.height)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("Settings"))
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 8)

            sidebarButton(id: "general", title: L10n.t("General"), symbol: "gearshape")
            sidebarButton(id: "floating", title: L10n.t("Floating Status"), symbol: "macwindow.on.rectangle")

            Text(L10n.t("Tools"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 2)

            ForEach(environment.registry.tools, id: \.id) { tool in
                sidebarButton(id: tool.id, title: tool.name, symbol: tool.symbol)
            }

            Spacer()

            Divider()
                .padding(.horizontal, 10)
            sidebarButton(id: "about", title: L10n.t("About"), symbol: "info.circle")
        }
        .padding(.bottom, 8)
    }

    private func sidebarButton(id: String, title: String, symbol: String) -> some View {
        let selected = selectedID == id
        return Button {
            selectedID = id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .frame(width: 20)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        switch selectedID {
        case "general":
            GeneralSettingsView(environment: environment)
        case "floating":
            FloatingSettingsView(environment: environment)
        case "about":
            AboutView(environment: environment)
        default:
            if let tool = environment.registry.tool(id: selectedID) {
                tool.makeSettingsView()
            } else {
                GeneralSettingsView(environment: environment)
            }
        }
    }
}

struct GeneralSettingsView: View {
    let environment: AppEnvironment

    var body: some View {
        Form {
            Section {
                Toggle(L10n.t("Launch at login"), isOn: Binding(
                    get: { environment.shellController.launchAtLoginEnabled },
                    set: { environment.shellController.setLaunchAtLogin($0) }
                ))
                if environment.shellController.launchAtLoginRequiresApproval {
                    Text(L10n.t("Approve Agent Helper in System Settings → General → Login Items."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let error = environment.shellController.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Toggle(L10n.t("Hide menu bar icon"), isOn: Binding(
                    get: { environment.settings.hideMenuBarIcon },
                    set: { environment.settings.hideMenuBarIcon = $0 }
                ))
            } header: {
                Text(L10n.t("General"))
            } footer: {
                Text(L10n.t("Agent Helper keeps running after the icon is hidden. To bring it back, open Settings via agenthelper://settings or run `agenthelper settings`."))
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { environment.shellController.refresh() }
    }
}

struct AboutView: View {
    let environment: AppEnvironment

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 56, height: 56)
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.appName)
                        .font(.title2.weight(.semibold))
                    Text(L10n.t("Keep your Mac awake while you work — manually or automatically while AI agents run."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text("v\(AppInfo.version)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("How it works"))
                    .font(.headline)
                bullet(L10n.t("Agent Helper lives in your menu bar and hosts small tools for working with AI coding agents. Keep Awake is the first tool; more can be added without changing the shell."))
                bullet(L10n.t("Agent Helper uses the macOS power assertion API — the same mechanism as caffeinate. It never changes system settings and never needs root."))
                bullet(L10n.t("Agents report lifecycle events through hooks (Codex, pi, OpenCode). If an agent crashes or is killed, its lease is released by a process liveness check."))
                bullet(L10n.t("Limitations: lid-close sleep, manual Sleep, and low-battery/thermal forced sleep cannot be prevented."))
                Text(L10n.format("Hook socket: %@", environment.integration.socketPath))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
            )
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


struct FloatingSettingsView: View {
    let environment: AppEnvironment

    var body: some View {
        Form {
            Section {
                Toggle(L10n.t("Show floating status window"), isOn: Binding(
                    get: { environment.settings.floatingWidgetEnabled },
                    set: { environment.settings.floatingWidgetEnabled = $0 }
                ))
                Picker(L10n.t("Position"), selection: Binding(
                    get: { environment.settings.floatingPosition },
                    set: { environment.settings.floatingPosition = $0 }
                )) {
                    ForEach(FloatingPosition.allCases, id: \.self) { position in
                        Text(position.title).tag(position)
                    }
                }
                .disabled(!environment.settings.floatingWidgetEnabled)
            } header: {
                Text(L10n.t("Floating Status"))
            } footer: {
                Text(L10n.t("Shows each tool's current status on the desktop. Drag the window near the left/right screen edges to snap to a side, or near the bottom-left/right corners to sit beside the Dock."))
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
