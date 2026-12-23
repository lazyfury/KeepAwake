import Foundation

/// How strongly KeepAwake should fight idle sleep.
public enum AwakeMode: String, Codable, Sendable, CaseIterable {
    /// Display stays on (and the system therefore cannot idle-sleep either).
    case screenOn
    /// Only the system is kept from idle sleep; the display may dim and turn off.
    case systemOnly

    public var priority: Int {
        switch self {
        case .screenOn: return 2
        case .systemOnly: return 1
        }
    }

    /// Picks the stronger of two modes (screenOn wins over systemOnly).
    public static func strongest(_ a: AwakeMode?, _ b: AwakeMode?) -> AwakeMode? {
        switch (a, b) {
        case (nil, nil): return nil
        case (let x?, nil): return x
        case (nil, let y?): return y
        case (let x?, let y?): return x.priority >= y.priority ? x : y
        }
    }

    public var title: String {
        switch self {
        case .screenOn: return L10n.t("Screen stays on")
        case .systemOnly: return L10n.t("Background only")
        }
    }

    /// Short label for segmented controls.
    public var shortTitle: String {
        switch self {
        case .screenOn: return L10n.t("Screen on")
        case .systemOnly: return L10n.t("Background")
        }
    }
}
