import AppKit

@MainActor
enum WindowPlacement {
    /// Restores a saved frame if present (clamped into the visible screen area),
    /// otherwise centers the window. Must be called after the content view
    /// controller is assigned and the content size is final — centering a window
    /// whose hosting view has not been laid out yet can place it off-screen.
    static func restoreOrCenter(_ window: NSWindow, autosaveName: String) {
        if window.setFrameUsingName(autosaveName), let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            var frame = window.frame
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        window.setFrameAutosaveName(autosaveName)
    }
}
