import AgentHookKit
import AppCore
import SwiftUI

public struct SettingsView: View {
    private let controller: AwakeController

    public init(controller: AwakeController) {
        self.controller = controller
    }

    public var body: some View {
        Form {
            generalSection
            keepAwakeSection
            agentsSection
            integrationsSection
            aboutSection
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
        .onAppear {
            controller.refreshAgentStatuses()
            controller.refreshLaunchAtLogin()
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section {
            Toggle(L10n.t("Launch at login"), isOn: Binding(
                get: { controller.launchAtLoginEnabled },
                set: { controller.setLaunchAtLogin($0) }
            ))
            if controller.launchAtLoginRequiresApproval {
                Text(L10n.t("Approve KeepAwake in System Settings → General → Login Items."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let error = controller.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Toggle(L10n.t("Show countdown in menu bar"), isOn: Binding(
                get: { controller.settings.showCountdownInMenuBar },
                set: { controller.settings.showCountdownInMenuBar = $0 }
            ))
            Toggle(L10n.t("Hide menu bar icon"), isOn: Binding(
                get: { controller.settings.hideMenuBarIcon },
                set: { controller.settings.hideMenuBarIcon = $0 }
            ))
        } header: {
            Text(L10n.t("General"))
        } footer: {
            Text(L10n.t("KeepAwake keeps running after the icon is hidden. To bring it back, open Settings via keepawake://settings or run `keepawake settings`."))
        }
    }

    // MARK: Keep Awake

    private var keepAwakeSection: some View {
        Section(L10n.t("Keep Awake")) {
            Picker(L10n.t("Default mode"), selection: Binding(
                get: { controller.settings.defaultMode },
                set: { controller.settings.defaultMode = $0 }
            )) {
                ForEach(AwakeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Picker(L10n.t("Default duration"), selection: Binding(
                get: { controller.settings.defaultDuration },
                set: { controller.settings.defaultDuration = $0 }
            )) {
                ForEach(durationChoices, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            Toggle(L10n.t("Battery guard"), isOn: Binding(
                get: { controller.settings.batteryGuardEnabled },
                set: { controller.settings.batteryGuardEnabled = $0 }
            ))
            if controller.settings.batteryGuardEnabled {
                Picker(L10n.t("Stop below"), selection: Binding(
                    get: { controller.settings.batteryGuardThreshold },
                    set: { controller.settings.batteryGuardThreshold = $0 }
                )) {
                    ForEach([10, 20, 30, 50], id: \.self) { value in
                        Text("\(value)%").tag(value)
                    }
                }
            }
            Toggle(L10n.t("Notify when keep awake stops automatically"), isOn: Binding(
                get: { controller.settings.notifyOnAutoStop },
                set: { controller.settings.notifyOnAutoStop = $0 }
            ))
        }
    }

    // MARK: AI Agents

    private var agentsSection: some View {
        Section {
            Toggle(L10n.t("Keep awake while AI agents are working"), isOn: Binding(
                get: { controller.settings.agentsEnabled },
                set: { controller.settings.agentsEnabled = $0 }
            ))
            Picker(L10n.t("Mode while agents work"), selection: Binding(
                get: { controller.settings.agentMode },
                set: { controller.settings.agentMode = $0 }
            )) {
                ForEach(AwakeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Picker(L10n.t("Idle timeout (when process is unknown)"), selection: Binding(
                get: { Int(controller.settings.agentIdleTTL / 60) },
                set: { controller.settings.agentIdleTTL = TimeInterval($0 * 60) }
            )) {
                ForEach([5, 15, 30, 60, 120], id: \.self) { minutes in
                    Text(L10n.format("%d min", minutes)).tag(minutes)
                }
            }
            Toggle(L10n.t("Show AI badge in menu bar"), isOn: Binding(
                get: { controller.settings.showAgentBadge },
                set: { controller.settings.showAgentBadge = $0 }
            ))
            Toggle(L10n.t("Keep awake as soon as an agent session opens"), isOn: Binding(
                get: { controller.settings.keepAwakeOnSessionStart },
                set: { controller.settings.keepAwakeOnSessionStart = $0 }
            ))
        } header: {
            Text(L10n.t("AI Agents"))
        } footer: {
            Text(L10n.t("Agents report lifecycle events through hooks. Once installed, the mapping is applied inside KeepAwake, so rule updates never require editing agent configs."))
        }
    }

    private var integrationsSection: some View {
        Section(L10n.t("Agent integrations")) {
            ForEach(controller.agentStatuses, id: \.agent) { status in
                agentRow(status)
            }
            if let message = controller.settingsMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func agentRow(_ status: AgentHookStatus) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(status.displayName).font(.body)
                Text(stateText(status)).font(.caption).foregroundStyle(.secondary)
                if let detail = status.detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(status.needsAttention ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                switch status.state {
                case .installed:
                    Button(L10n.t("Reinstall")) { controller.install(agent: status.agent) }
                    Button(L10n.t("Uninstall")) { controller.uninstall(agent: status.agent) }
                case .notInstalled:
                    Button(L10n.t("Install")) { controller.install(agent: status.agent) }
                case .detectedAbsent, .unsupported:
                    EmptyView()
                }
            }
            .controlSize(.small)
        }
    }

    private func stateText(_ status: AgentHookStatus) -> String {
        switch status.state {
        case .installed: return L10n.t("Installed")
        case .notInstalled: return L10n.t("Not installed")
        case .detectedAbsent: return L10n.t("Not detected on this Mac")
        case .unsupported: return L10n.t("Not available yet")
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section(L10n.t("About")) {
            LabeledContent(L10n.t("Version"), value: AppInfo.version)
            Text(L10n.t("KeepAwake uses the macOS power assertion API — the same mechanism as caffeinate. It never changes system settings and never needs root."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = controller.integration.serverError {
                Text(L10n.format("Hook socket unavailable: %@", error))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text(L10n.format("Hook socket: %@", controller.integration.socketPath))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    /// Presets plus the current value when it is a custom duration chosen from
    /// the popover, so the Picker always has a matching tag to display.
    private var durationChoices: [DurationOption] {
        let current = controller.settings.defaultDuration
        if DurationOption.presets.contains(current) {
            return DurationOption.presets
        }
        return DurationOption.presets + [current]
    }
}
