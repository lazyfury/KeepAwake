import AppCore
import Foundation
import IOKit.ps

/// Reads AC/battery state via IOKit and reports change notifications.
@MainActor
public final class PowerSourceMonitor: PowerSourceReading {
    public var onChange: (() -> Void)?
    private var runLoopSource: CFRunLoopSource?

    public init() {
        startObserving()
    }

    public var snapshot: PowerSnapshot {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return .unknown
        }
        var source: PowerSource = .unknown
        if let provided = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String? {
            if provided == kIOPSACPowerValue as String {
                source = .ac
            } else if provided == kIOPSBatteryPowerValue as String {
                source = .battery
            }
        }

        var percent: Int?
        if let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for item in list {
                guard let description = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any] else {
                    continue
                }
                let type = description[kIOPSTypeKey] as? String
                let isBattery = type == kIOPSInternalBatteryType as String || type == kIOPSUPSType as String
                guard isBattery else { continue }
                if let current = description[kIOPSCurrentCapacityKey] as? Int,
                   let maximum = description[kIOPSMaxCapacityKey] as? Int,
                   maximum > 0 {
                    percent = min(100, max(0, Int((Double(current) / Double(maximum) * 100.0).rounded())))
                }
                if source == .unknown {
                    if let state = description[kIOPSPowerSourceStateKey] as? String {
                        if state == kIOPSACPowerValue as String {
                            source = .ac
                        } else if state == kIOPSBatteryPowerValue as String {
                            source = .battery
                        }
                    }
                }
            }
        }
        return PowerSnapshot(source: source, batteryPercent: percent)
    }

    private func startObserving() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                monitor.onChange?()
            }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
    }
}
