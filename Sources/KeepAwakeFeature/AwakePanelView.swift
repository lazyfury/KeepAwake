import AppCore
import SwiftUI

/// Popover body for the Keep Awake tool. The shell renders the app header and
/// tool switcher above it, so this view is a fixed-size panel without chrome.
public struct AwakePanelView: View {
    /// Fixed size: NSPopover must know the final size before showing.
    public static let contentSize = CGSize(width: 320, height: 212)

    private let controller: AwakeController

    @State private var showingCustomDuration = false
    @State private var customMinutes = "45"

    public init(controller: AwakeController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusBlock
            modePicker
            durationRow
            Divider()
            footer
        }
        .padding(14)
        .frame(width: Self.contentSize.width, height: Self.contentSize.height, alignment: .top)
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

    private var statusBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(controller.headline)
                    .font(.title3.weight(.semibold))
                if let subheadline = controller.subheadline {
                    Text(subheadline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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
    }

    private var modePicker: some View {
        Picker(
            "",
            selection: Binding(
                get: { controller.pickerMode },
                set: { controller.setPickerMode($0) }
            )
        ) {
            ForEach(AwakeMode.allCases, id: \.self) { mode in
                Text(mode.shortTitle).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help(L10n.t("Screen on also prevents the system from idle-sleeping. Background only lets the display sleep."))
    }

    private var durationRow: some View {
        HStack(spacing: 6) {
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
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Custom duration…"))
            .accessibilityLabel(L10n.t("Custom duration"))
        }
    }

    private func durationChip(_ option: DurationOption) -> some View {
        let selected = controller.selectedDurationOption == option
        return Button {
            controller.selectDuration(option)
        } label: {
            Text(option.chipTitle)
                .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(option.title)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: controller.powerSymbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(controller.powerText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if controller.hasActiveAgents {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                    Text(L10n.t("AI agent"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
