import AppCore
import SwiftUI

/// A feature contributes one panel to the popover and, when several features
/// exist, an entry in a switcher. Keep Awake is the only feature today.
@MainActor
public protocol AppFeature: AnyObject {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    func makePanel() -> AnyView
}

@MainActor
public final class FeatureRegistry {
    public let features: [any AppFeature]

    public init(features: [any AppFeature]) {
        self.features = features
    }

    public var primaryFeature: (any AppFeature)? { features.first }
}
