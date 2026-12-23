import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs: DockPrefs
    private let hideDock: Bool
    private var taskbar: TaskbarController?
    private var signalSources: [DispatchSourceSignal] = []
    private var restored = false

    init(prefs: DockPrefs, hideDock: Bool) {
        self.prefs = prefs
        self.hideDock = hideDock
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = TaskbarController()
        controller.start()
        taskbar = controller
        installSignalHandlers()
        print("dockui running (hideDock=\(hideDock)). Stop with Ctrl-C or the power button in the taskbar.")
    }

    func applicationWillTerminate(_ notification: Notification) {
        restoreIfNeeded()
    }

    private func restoreIfNeeded() {
        guard !restored else { return }
        restored = true
        taskbar?.stop()
        if hideDock {
            do {
                try prefs.restore()
                print("Dock preferences restored.")
            } catch {
                fputs("failed to restore Dock: \(error)\n", stderr)
            }
        }
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor in
                    self?.restoreIfNeeded()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

@MainActor
func run() {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.contains("--help") || args.contains("-h") {
        print("""
        dockui — hide the system Dock and show a minimal custom taskbar prototype.

          dockui                 hide the Dock, show the taskbar, restore on exit
          dockui --no-hide-dock  show the taskbar without touching Dock preferences
          dockui --restore       restore the Dock from the saved backup and exit
        """)
        exit(0)
    }

    let prefs = DockPrefs()
    if args.contains("--restore") {
        do {
            try prefs.restore()
            print("Dock restored.")
            exit(0)
        } catch {
            fputs("restore failed: \(error)\n", stderr)
            exit(1)
        }
    }

    let hideDock = !args.contains("--no-hide-dock")
    if hideDock {
        do {
            try prefs.hideDock()
            print("Dock hidden (autohide=true, autohide-delay=1000).")
        } catch {
            fputs("failed to hide Dock: \(error)\n", stderr)
            exit(1)
        }
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate(prefs: prefs, hideDock: hideDock)
    app.delegate = delegate
    app.run()
}

run()
