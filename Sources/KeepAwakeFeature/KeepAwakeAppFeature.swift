import FeatureKit
import SwiftUI

/// The Keep Awake feature as seen by the popover shell.
@MainActor
public final class KeepAwakeAppFeature: AppFeature {
    public let id = "keep-awake"
    public let title = "Keep Awake"
    public let symbol = "cup.and.saucer.fill"

    private let controller: AwakeController
    private let onOpenSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void

    public init(
        controller: AwakeController,
        onOpenSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.controller = controller
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    public func makePanel() -> AnyView {
        AnyView(
            AwakePanelView(
                controller: controller,
                onOpenSettings: onOpenSettings,
                onQuit: onQuit
            )
        )
    }
}
