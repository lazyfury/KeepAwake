import Foundation

/// Minimal localization helper. Source strings are English and act as the key;
/// Chinese lives in `zh-Hans.lproj/Localizable.strings` inside the app bundle.
public enum L10n {
    public static func t(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, value: key, comment: "")
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }
}
