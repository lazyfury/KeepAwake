import AppCore
import SwiftUI

/// Settings detail pane for the Keep Awake tool (rendered inside the shell's
/// settings window sidebar).
public struct KeepAwakeSettingsView: View {
    private let controller: AwakeController

    public init(controller: AwakeController) {
        self.controller = controller
    }

    public var body: some View {
        Form {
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
                Toggle(L10n.t("Show countdown in menu bar"), isOn: Binding(
                    get: { controller.settings.showCountdownInMenuBar },
                    set: { controller.settings.showCountdownInMenuBar = $0 }
                ))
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
                Text(L10n.t("Agents report lifecycle events through hooks. Once installed, the mapping is applied inside Agent Helper, so rule updates never require editing agent configs."))
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
