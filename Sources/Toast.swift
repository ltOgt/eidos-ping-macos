import AppKit

/// Small floating panel anchored under the menubar status item that briefly
/// shows the agent name and ping body, then auto-dismisses. Non-interactive
/// — for clicks/buttons the user opens the full popover via the icon.
final class Toast {
    private static var current: NSPanel?

    static func show(agent: String, body: String, anchor: NSStatusBarButton, duration: TimeInterval = 3.5) {
        // Replace any toast currently up so rapid pings don't pile windows.
        current?.close()

        let W: CGFloat = 320
        let H: CGFloat = 56

        // Convert the menubar button's frame to screen coordinates so we can
        // anchor the toast directly underneath it.
        guard let buttonWindow = anchor.window else { return }
        let frameInButton = anchor.bounds
        let frameInWindow = anchor.convert(frameInButton, to: nil)
        let frameOnScreen = buttonWindow.convertToScreen(frameInWindow)
        let x = frameOnScreen.midX - W / 2
        let y = frameOnScreen.minY - H - 4

        let panel = NSPanel(
            contentRect: NSRect(x: x, y: y, width: W, height: H),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        let bg = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        bg.material = .popover
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        bg.layer?.masksToBounds = true
        panel.contentView = bg

        let title = NSTextField(labelWithString: agent)
        title.font = .boldSystemFont(ofSize: 12)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.frame = NSRect(x: 12, y: H - 24, width: W - 24, height: 16)

        let bodyLabel = NSTextField(labelWithString: body)
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.lineBreakMode = .byTruncatingTail
        bodyLabel.maximumNumberOfLines = 1
        bodyLabel.frame = NSRect(x: 12, y: 8, width: W - 24, height: 16)

        bg.addSubview(title)
        bg.addSubview(bodyLabel)

        panel.orderFrontRegardless()
        current = panel

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak panel] in
            if Toast.current === panel {
                Toast.current = nil
            }
            panel?.close()
        }
    }
}
