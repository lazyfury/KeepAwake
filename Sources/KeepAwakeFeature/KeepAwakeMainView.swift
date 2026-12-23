import AgentHookKit
import AppCore
import SwiftUI

/// Main-window detail pane for the Keep Awake tool.
public struct KeepAwakeMainView: View {
    private let controller: AwakeController

    @State private var showingCustomDuration = false
    @State private var customMinutes = "45"

    public init(controller: AwakeController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            statusCard
            agentCard
            aboutCard
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert(L10n.t("Custom duration"), isPresented: $showingCustomDuration) {
            TextField(L10n.t("Minutes"), text: $customMinutes)
            Button(L10n.t("Start")) {
                if let minutes = Int(customMinutes.trimmingCharacters(in: .whitespaces)) {
                    controller.selectCustomDuration(minutes: minutes)
                }
            }
            Button(L10n.t("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("Enter minutes (1–1440). Clicking a duration starts or reschedules the session."))
        }
    }

    // MARK: Status + controls

    private var awakeBinding: Binding<Bool> {
        Binding(
            get: { controller.isActive },
            set: { newValue in
                if newValue != controller.isActive {
                    controller.toggleAwake()
                }
            }
        )
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(controller.headline)
                        .font(.title3.weight(.semibold))
                    if let subheadline = controller.subheadline {
                        Text(subheadline)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Toggle("", isOn: awakeBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .accessibilityLabel(L10n.t("Keep awake"))
            }

            Picker(
                "",
                selection: Binding(
                    get: { controller.pickerMode },
                    set: { controller.setPickerMode($0) }
                )
            ) {
                ForEach(AwakeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                ForEach(DurationOption.presets, id: \.self) { option in
                    durationChip(option)
                }
                Button {
                    if case .minutes(let m) = controller.selectedDurationOption,
                       !DurationOption.presets.contains(.minutes(m)) {
                        customMinutes = String(m)
                    }
                    showingCustomDuration = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help(L10n.t("Custom duration…"))
                .accessibilityLabel(L10n.t("Custom duration"))
            }

            Divider()

            HStack(spacing: 6) {
                Image(systemName: controller.powerSymbol)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(controller.powerText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if controller.hasActiveAgents {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                        Text(L10n.t("AI agent"))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(KeepAwakeStyle.card)
    }

    private func durationChip(_ option: DurationOption) -> some View {
        let selected = controller.selectedDurationOption == option
        return Button {
            controller.selectDuration(option)
        } label: {
            Text(option.chipTitle)
                .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(option.title)
    }

    // MARK: AI agents

    private var agentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("AI Agents"))
                    .font(.headline)
                Spacer()
                if !controller.coordinator.leases.isEmpty {
                    Text(L10n.format("%d sessions", controller.coordinator.leases.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(L10n.t("Keep awake while AI agents are working"), isOn: Binding(
                get: { controller.settings.agentsEnabled },
                set: { controller.settings.agentsEnabled = $0 }
            ))

            if controller.settings.agentsEnabled {
                Picker(L10n.t("Mode while agents work"), selection: Binding(
                    get: { controller.settings.agentMode },
                    set: { controller.settings.agentMode = $0 }
                )) {
                    ForEach(AwakeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                if controller.coordinator.leases.isEmpty {
                    Text(L10n.t("No AI agent is working right now."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(controller.coordinator.leases) { lease in
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tint)
                                Text(AgentEventRules.displayName(for: lease.agent))
                                    .font(.callout.weight(.medium))
                                Text(sessionLabel(for: lease.key))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(lease.acquiredAt, style: .time)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Text(L10n.t("Agent hooks are installed and repaired in the Agent Integrations tool."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(KeepAwakeStyle.card)
    }

    private func sessionLabel(for key: String) -> String {
        let session = key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
        if session.count <= 18 { return session }
        return String(session.prefix(8)) + "…" + String(session.suffix(6))
    }

    // MARK: About

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("How it works"))
                .font(.headline)
            bullet(L10n.t("Agent Helper uses the macOS power assertion API — the same mechanism as caffeinate. It never changes system settings and never needs root."))
            bullet(L10n.t("Screen on also prevents the system from idle-sleeping. Background only lets the display sleep."))
            bullet(L10n.t("Agents report lifecycle events through hooks (Codex, pi, OpenCode). If an agent crashes or is killed, its lease is released by a process liveness check."))
            bullet(L10n.t("Limitations: lid-close sleep, manual Sleep, and low-battery/thermal forced sleep cannot be prevented."))
        }
        .padding(16)
        .background(KeepAwakeStyle.card)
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

enum KeepAwakeStyle {
    static var card: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
