import AgentHookKit
import AppCore
import Foundation
import IntegrationKit
import Observation
import PowerKit

/// UI-facing observable controller. Owns the 1-second ticker and exposes
/// high-level actions and display strings to the popover / settings window.
@MainActor
@Observable
public final class AwakeController {
    public let coordinator: AwakeCoordinator
    public let settings: SettingsStore
    public let integration: AgentIntegrationService
    public let installers: HookInstallerRegistry
    public let launchAtLogin: LaunchAtLoginService

    @ObservationIgnored private let power: PowerSourceReading
    @ObservationIgnored private let driver: IOPMAssertionDriver
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private var timer: Timer?

    public private(set) var now: Date
    public private(set) var powerSnapshot: PowerSnapshot = .unknown
    public private(set) var agentStatuses: [AgentHookStatus] = []
    public private(set) var cliPath: String = CLIPaths.currentCLIPath()

    public var launchAtLoginEnabled = false
    public var launchAtLoginRequiresApproval = false
    public var launchAtLoginError: String?
    /// Transient message for the settings window (install/uninstall results).
    public var settingsMessage: String?
    /// Non-fatal runtime message for the popover (e.g. socket unavailable).
    public var errorMessage: String?

    public init(
        coordinator: AwakeCoordinator,
        settings: SettingsStore,
        integration: AgentIntegrationService,
        power: PowerSourceReading,
        clock: Clock,
        driver: IOPMAssertionDriver,
        launchAtLogin: LaunchAtLoginService,
        installers: HookInstallerRegistry
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.integration = integration
        self.power = power
        self.clock = clock
        self.driver = driver
        self.launchAtLogin = launchAtLogin
        self.installers = installers
        self.now = clock.now
    }

    // MARK: Lifecycle

    public func start() {
        power.onChange = { [weak self] in
            self?.powerChanged()
        }
        refreshPower()
        integration.start()
        if let serverError = integration.serverError {
            errorMessage = L10n.format("Hook socket unavailable: %@", serverError)
        }
        refreshAgentStatuses()
        refreshLaunchAtLogin()

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        integration.stop()
        coordinator.willTerminate()
        driver.releaseActivityAssertion()
    }

    public func tick() {
        now = clock.now
        refreshPower()
        coordinator.tick(now: now)
    }

    public func powerChanged() {
        now = clock.now
        refreshPower()
        coordinator.powerChanged()
    }

    private func refreshPower() {
        let snapshot = power.snapshot
        if snapshot != powerSnapshot {
            powerSnapshot = snapshot
        }
    }

    // MARK: Derived state

    public var isActive: Bool { coordinator.isActive }
    public var hasActiveAgents: Bool { coordinator.hasAgentLeases && settings.agentsEnabled }

    public var pickerMode: AwakeMode {
        if let manual = coordinator.manual { return manual.mode }
        if hasActiveAgents { return coordinator.appliedMode ?? settings.agentMode }
        return settings.defaultMode
    }

    /// The duration chip to highlight.
    public var selectedDurationOption: DurationOption {
        if coordinator.manual != nil { return coordinator.manualDurationOption }
        return settings.defaultDuration
    }

    public var headline: String {
        if coordinator.isActive { return L10n.t("Keeping awake") }
        if coordinator.batteryPaused { return L10n.t("Paused: battery low") }
        if coordinator.suppression { return L10n.t("Paused for this session") }
        return L10n.t("Not keeping awake")
    }

    public var subheadline: String? {
        // Paused states win over source descriptions: e.g. while battery-paused
        // with leases still tracked, do not claim "Codex is working" as if awake.
        if coordinator.batteryPaused {
            return L10n.format("Battery is at or below %d%%.", settings.batteryGuardThreshold)
        }
        if coordinator.suppression {
            return L10n.t("Agents are still running. The next prompt will resume.")
        }
        if let manual = coordinator.manual, let remaining = manual.remaining(now: now) {
            return L10n.format("Time left %@", DurationFormat.full(remaining))
        }
        if hasActiveAgents {
            let names = coordinator.agentNames
                .map { AgentEventRules.displayName(for: $0) }
                .joined(separator: ", ")
            let count = coordinator.leases.count
            if count <= 1 {
                return L10n.format("%@ is working", names)
            }
            return L10n.format("%@ is working · %d sessions", names, count)
        }
        if coordinator.isActive {
            return L10n.t("Indefinitely")
        }
        if let error = coordinator.lastError {
            return error
        }
        return nil
    }

    public var powerText: String {
        switch powerSnapshot.source {
        case .ac:
            if let percent = powerSnapshot.batteryPercent {
                return L10n.format("Plugged in · %d%%", percent)
            }
            return L10n.t("Plugged in")
        case .battery:
            if let percent = powerSnapshot.batteryPercent {
                return L10n.format("On battery · %d%%", percent)
            }
            return L10n.t("On battery")
        case .unknown:
            return L10n.t("Power source unknown")
        }
    }

    public var powerSymbol: String {
        switch powerSnapshot.source {
        case .ac:
            return "bolt.fill"
        case .battery:
            let percent = powerSnapshot.batteryPercent ?? 100
            if percent >= 88 { return "battery.100" }
            if percent >= 63 { return "battery.75" }
            if percent >= 38 { return "battery.50" }
            if percent >= 13 { return "battery.25" }
            return "battery.0"
        case .unknown:
            return "powerplug"
        }
    }

    public var menuBarTitle: String {
        if settings.showCountdownInMenuBar,
           let manual = coordinator.manual,
           let remaining = manual.remaining(now: now) {
            return DurationFormat.menuBar(remaining)
        }
        if hasActiveAgents, settings.showAgentBadge {
            return "AI"
        }
        return ""
    }

    public var popoverError: String? {
        errorMessage
    }

    // MARK: Actions — keep awake

    public func toggleAwake() {
        if coordinator.isActive {
            coordinator.stopAllManually()
        } else {
            coordinator.startManual(mode: settings.defaultMode, duration: settings.defaultDuration)
        }
    }

    /// Chip click: remember the choice; if a manual session is running, reschedule
    /// it; otherwise start one right away.
    public func selectDuration(_ option: DurationOption) {
        settings.defaultDuration = option
        if coordinator.manual != nil {
            coordinator.setManualDuration(option)
        } else {
            coordinator.startManual(mode: settings.defaultMode, duration: option)
        }
    }

    public func selectCustomDuration(minutes: Int) {
        let clamped = max(1, min(24 * 60, minutes))
        selectDuration(.minutes(clamped))
    }

    public func setPickerMode(_ mode: AwakeMode) {
        if coordinator.manual != nil {
            coordinator.setManualMode(mode)
        } else if hasActiveAgents {
            settings.agentMode = mode
        } else {
            settings.defaultMode = mode
        }
    }

    // MARK: Actions — agent integrations

    public func refreshAgentStatuses() {
        cliPath = CLIPaths.currentCLIPath()
        agentStatuses = installers.statuses(cliPath: cliPath)
    }

    public func install(agent: String) {
        guard let installer = installers.installer(for: agent) else { return }
        cliPath = CLIPaths.currentCLIPath()
        do {
            try installer.install(cliPath: cliPath)
            settingsMessage = L10n.format("%@ hooks installed.", installer.displayName)
        } catch {
            settingsMessage = error.localizedDescription
        }
        refreshAgentStatuses()
    }

    public func uninstall(agent: String) {
        guard let installer = installers.installer(for: agent) else { return }
        do {
            try installer.uninstall()
            settingsMessage = L10n.format("%@ hooks removed.", installer.displayName)
        } catch {
            settingsMessage = error.localizedDescription
        }
        refreshAgentStatuses()
    }

    // MARK: Actions — launch at login

    public func refreshLaunchAtLogin() {
        launchAtLoginEnabled = launchAtLogin.isEnabled
        launchAtLoginRequiresApproval = launchAtLogin.requiresApproval
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLogin.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = L10n.format("Could not update login item: %@", error.localizedDescription)
        }
        refreshLaunchAtLogin()
    }
}
