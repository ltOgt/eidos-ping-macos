import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var store: PingStore!
    private var controller: MenuBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Screen Recording permission is required for kCGWindowName to return
        // titles (otherwise it's nil for windows on other Spaces). Without
        // titles we can't pick the right window when the host app has many.
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            // Simple text glyph as the menubar icon. SF Symbol equivalents would
            // need a bundled Info.plist; keeping this build-script-friendly.
            button.title = "•"
            button.target = self
            button.action = #selector(togglePopover(_:))
        }

        popover = NSPopover()
        // .applicationDefined: closing is controlled by our auto-hide timer
        // and X buttons. .transient auto-closes when any other window
        // activates (e.g. NC notification fired by ping.sh), which made the
        // popover dismiss before the next ping could be seen.
        popover.behavior = .applicationDefined
        popover.animates = true

        controller = MenuBarController(popover: popover, statusItem: statusItem)
        popover.contentViewController = controller

        store = PingStore()
        // Seed the visible ring with recent pings from disk so the user can
        // review what they missed while the aggregator wasn't running.
        let seed = store.recentPings(limit: 8)
        controller.seed(seed)
        store.onNewPing = { [weak self] ping in
            DispatchQueue.main.async {
                self?.controller.add(ping)
                if let button = self?.statusItem.button {
                    Toast.show(agent: ping.name, body: ping.tldr, anchor: button)
                }
            }
        }
        store.start()
        // Cold start: aggregator was launched by ping.sh, the triggering ping
        // is already in the seed. Show a toast for the most recent ping so
        // the user sees it. The full popover is reserved for explicit clicks.
        if let latest = seed.first, let button = statusItem.button {
            DispatchQueue.main.async { [weak self] in
                Toast.show(agent: latest.name, body: latest.tldr, anchor: button)
                self?.controller.bumpUnread()
            }
        }
    }

    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            controller.scheduleAutoHide()
            controller.clearUnread()
        }
    }
}
