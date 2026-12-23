import AgentHookKit
import AppCore
import SwiftUI

/// Content of the main window: status overview, quick controls, active agent
/// leases, integration summary and a short explanation of how KeepAwake works.
public struct MainView: View {
    private let controller: AwakeController
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    @State private var showingCustomDuration = false
    @State private var customMinutes = "45"

    public init(
        controller: AwakeController,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.controller = controller
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusCard
                agentsCard
                actionsRow
                aboutCard
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 580, height: 660)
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

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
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
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("KeepAwake")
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
        .background(cardBackground)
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

    private var agentsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("AI Agent activity"))
                    .font(.headline)
                Spacer()
                if !controller.coordinator.leases.isEmpty {
                    Text(L10n.format("%d sessions", controller.coordinator.leases.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                ForEach(controller.agentStatuses, id: \.agent) { status in
                    HStack(spacing: 8) {
                        Text(status.displayName)
                            .font(.callout)
                        Text(stateText(status))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if status.needsAttention {
                            Text(L10n.t("Needs trust"))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                    }
                }
            }

            Button(L10n.t("Manage agent integrations in Settings…")) {
                onOpenSettings()
            }
            .buttonStyle(.link)
            .font(.callout)
        }
        .padding(16)
        .background(cardBackground)
    }

    private func sessionLabel(for key: String) -> String {
        let session = key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
        if session.count <= 18 { return session }
        return String(session.prefix(8)) + "…" + String(session.suffix(6))
    }

    private func stateText(_ status: AgentHookStatus) -> String {
        switch status.state {
        case .installed: return L10n.t("Installed")
        case .notInstalled: return L10n.t("Not installed")
        case .detectedAbsent: return L10n.t("Not detected on this Mac")
        case .unsupported: return L10n.t("Not available yet")
        }
    }

    // MARK: Actions

    private var actionsRow: some View {
        HStack(spacing: 10) {
            Button {
                onOpenSettings()
            } label: {
                Label(L10n.t("Open Settings…"), systemImage: "gearshape")
            }
            .buttonStyle(.borderedProminent)

            Toggle(L10n.t("Hide menu bar icon"), isOn: Binding(
                get: { controller.settings.hideMenuBarIcon },
                set: { controller.settings.hideMenuBarIcon = $0 }
            ))
            .toggleStyle(.checkbox)

            Spacer()

            Button(L10n.t("Quit KeepAwake")) {
                onQuit()
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: About

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("How it works"))
                .font(.headline)
            bullet(L10n.t("KeepAwake uses the macOS power assertion API — the same mechanism as caffeinate. It never changes system settings and never needs root."))
            bullet(L10n.t("Screen on also prevents the system from idle-sleeping. Background only lets the display sleep."))
            bullet(L10n.t("Agents report lifecycle events through hooks (Codex, pi, OpenCode). If an agent crashes or is killed, its lease is released by a process liveness check."))
            bullet(L10n.t("Limitations: lid-close sleep, manual Sleep, and low-battery/thermal forced sleep cannot be prevented."))
            Text(L10n.format("Hook socket: %@", controller.integration.socketPath))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
                .padding(.top, 2)
        }
        .padding(16)
        .background(cardBackground)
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

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
