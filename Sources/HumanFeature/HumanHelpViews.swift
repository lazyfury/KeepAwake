import AppCore
import SwiftUI

/// The floating instruction card shown near the target position.
struct HumanHelpCardView: View {
    let request: HumanHelpRequest
    let onDone: (String) -> Void
    let onCancel: () -> Void

    @State private var note = ""

    private var steps: [String] {
        request.steps
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Text(request.message)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(30)
                .textSelection(.enabled)
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(Color.accentColor))
                            Text(step)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .lineLimit(4)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            TextField(L10n.t("Optional note for the agent"), text: $note)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
            HStack(spacing: 10) {
                Button(L10n.t("Cancel"), role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button {
                    onDone(note.trimmingCharacters(in: .whitespacesAndNewlines))
                } label: {
                    Label(L10n.t("Done"), systemImage: "checkmark")
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 400, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.18))
                Image(systemName: "hand.point.up.left.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        if let title = request.title, !title.isEmpty { return title }
        return L10n.t("Help needed")
    }

    private var subtitle: String? {
        guard let agent = request.agent, !agent.isEmpty else { return nil }
        return L10n.format("Requested by %@", agent)
    }
}

/// Pulsing highlight ring drawn over the anchor point/region (click-through).
struct HumanHelpHighlightView: View {
    @State private var pulsing = false

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.accentColor, lineWidth: 4)
            .shadow(color: Color.accentColor.opacity(pulsing ? 0.9 : 0.35), radius: pulsing ? 10 : 3)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
            )
            .padding(8)
            .scaleEffect(pulsing ? 1.03 : 0.985)
            .opacity(pulsing ? 1 : 0.7)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

// MARK: - Popover

public struct HumanHelpPopoverView: View {
    public static let contentSize = CGSize(width: 320, height: 176)

    private let controller: HumanHelpController

    public init(controller: HumanHelpController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let active = controller.active, let request = active.request {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(request.title?.isEmpty == false ? request.title! : L10n.t("Help needed"))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if controller.waitCount > 1 {
                        Text(L10n.format("%d waiting", controller.waitCount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(request.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !request.steps.isEmpty {
                    Text(L10n.format("%d steps on screen", request.steps.count))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button(L10n.t("Cancel")) {
                        controller.cancelActive()
                    }
                    .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                    Button(L10n.t("Done")) {
                        controller.completeActive()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.fill")
                        .foregroundStyle(.secondary)
                    Text(L10n.t("No help requests right now."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(L10n.t("Agents ask for help through the ask_human MCP tool or `agenthelper human ask`."))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: Self.contentSize.width, height: Self.contentSize.height, alignment: .topLeading)
    }
}

// MARK: - Main window / settings pane

public struct HumanHelpMainView: View {
    private let controller: HumanHelpController

    public init(controller: HumanHelpController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            statusCard
            if !controller.history.isEmpty {
                historyCard
            }
            usageCard
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "hand.point.up.left.fill")
                    .foregroundStyle(Color.accentColor)
                Text(L10n.t("Human Help"))
                    .font(.headline)
                Spacer()
                Text(controller.active == nil ? L10n.t("Idle") : L10n.t("Waiting for you"))
                    .font(.caption)
                    .foregroundStyle(controller.active == nil ? Color.secondary : Color.accentColor)
            }
            if let active = controller.active, let request = active.request {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.title?.isEmpty == false ? request.title! : L10n.t("Help needed"))
                        .font(.callout.weight(.semibold))
                    Text(request.message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if !request.steps.isEmpty {
                        ForEach(Array(request.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(index + 1).")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(step)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if controller.waitCount > 1 {
                        Text(L10n.format("%d waiting", controller.waitCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button(L10n.t("Cancel")) {
                            controller.cancelActive()
                        }
                        Button(L10n.t("Done")) {
                            controller.completeActive()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                )
            } else {
                Text(L10n.t("No help requests right now."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(HumanHelpStyle.card)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("Recent requests"))
                    .font(.headline)
                Spacer()
                Button(L10n.t("Clear")) {
                    controller.clearHistory()
                }
                .controlSize(.small)
            }
            ForEach(controller.history.prefix(8)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(stateTitle(item.state))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stateColor(item.state))
                        if let title = item.request?.title, !title.isEmpty {
                            Text(title)
                                .font(.callout)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    if let message = item.request?.message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if let note = item.note, !note.isEmpty {
                        Text(L10n.format("Note: %@", note))
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if item.id != controller.history.prefix(8).last?.id {
                    Divider()
                }
            }
        }
        .padding(16)
        .background(HumanHelpStyle.card)
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("How agents ask you"))
                .font(.headline)
            Text(L10n.t("Agents call the ask_human MCP tool (register `agenthelper mcp` in their MCP settings) or run the CLI:"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("agenthelper human ask --message \"…\" --x 400 --y 300")
                .font(.caption.monospaced())
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
                .textSelection(.enabled)
            Text(L10n.t("x/y are screen points with a top-left origin on the primary display; add --width/--height to highlight a region. The floating card appears next to the target and waits for your Done or Cancel."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(HumanHelpStyle.card)
    }

    private func stateTitle(_ state: HumanHelpState) -> String {
        switch state {
        case .pending: return L10n.t("Waiting")
        case .completed: return L10n.t("Completed")
        case .cancelled: return L10n.t("Cancelled")
        case .timedOut: return L10n.t("Timed out")
        }
    }

    private func stateColor(_ state: HumanHelpState) -> Color {
        switch state {
        case .pending: return .accentColor
        case .completed: return .green
        case .cancelled: return .secondary
        case .timedOut: return .orange
        }
    }
}

enum HumanHelpStyle {
    static var card: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.045))
    }
}
