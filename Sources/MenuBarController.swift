import AppKit
import ApplicationServices

class MenuBarController: NSViewController {
    private var stackView: NSStackView!
    private var pings: [Ping] = []
    private weak var popover: NSPopover?
    private weak var statusItem: NSStatusItem?
    private var hideTimer: Timer?
    private var unread: Int = 0

    private let maxPings = 8
    private let autoHideSeconds: TimeInterval = 10
    private let popoverWidth: CGFloat = 420

    init(popover: NSPopover, statusItem: NSStatusItem) {
        self.popover = popover
        self.statusItem = statusItem
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: popoverWidth, height: 60))
        stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.spacing = 6
        stackView.alignment = .leading
        stackView.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: v.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            v.widthAnchor.constraint(equalToConstant: popoverWidth),
        ])
        view = v
        rebuild()
    }

    func seed(_ pings: [Ping]) {
        self.pings = Array(pings.prefix(maxPings))
        rebuild()
    }

    func add(_ ping: Ping) {
        pings.insert(ping, at: 0)
        if pings.count > maxPings {
            pings = Array(pings.prefix(maxPings))
        }
        unread += 1
        updateBadge()
        rebuild()
    }

    func show() {
        guard let popover = popover, let button = statusItem?.button else { return }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        scheduleAutoHide()
    }

    func clearUnread() {
        unread = 0
        updateBadge()
    }

    func bumpUnread(by n: Int = 1) {
        unread += n
        updateBadge()
    }

    private func updateBadge() {
        guard let button = statusItem?.button else { return }
        button.title = unread > 0 ? "• \(unread)" : "•"
    }

    func scheduleAutoHide() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: autoHideSeconds, repeats: false) { [weak self] _ in
            self?.popover?.performClose(nil)
        }
    }

    private func rebuild() {
        guard let stackView = stackView else { return }
        for v in stackView.arrangedSubviews { v.removeFromSuperview() }

        if pings.isEmpty {
            let empty = NSTextField(labelWithString: "No pings yet.")
            empty.textColor = .secondaryLabelColor
            empty.font = .systemFont(ofSize: 12)
            stackView.addArrangedSubview(empty)
        } else {
            for (idx, ping) in pings.enumerated() {
                stackView.addArrangedSubview(makeRow(ping: ping, idx: idx))
            }
        }
        resizePopover()
    }

    private func resizePopover() {
        guard let popover = popover else { return }
        view.layoutSubtreeIfNeeded()
        let height = max(50, view.fittingSize.height)
        popover.contentSize = NSSize(width: popoverWidth, height: height)
    }

    private func makeRow(ping: Ping, idx: Int) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY

        let titleLine = NSStackView()
        titleLine.orientation = .horizontal
        titleLine.spacing = 6
        titleLine.alignment = .firstBaseline

        let title = NSTextField(labelWithString: "[\(ping.name)] \(ping.type)")
        title.font = .boldSystemFont(ofSize: 12)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let ts = NSTextField(labelWithString: formatTime(ping.ts))
        ts.font = .systemFont(ofSize: 11)
        ts.textColor = .tertiaryLabelColor
        ts.setContentHuggingPriority(.required, for: .horizontal)

        titleLine.addArrangedSubview(title)
        titleLine.addArrangedSubview(ts)

        let body = NSTextField(labelWithString: ping.tldr)
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.lineBreakMode = .byTruncatingTail
        body.maximumNumberOfLines = 1
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textCol = NSStackView()
        textCol.orientation = .vertical
        textCol.spacing = 1
        textCol.alignment = .leading
        textCol.addArrangedSubview(titleLine)
        textCol.addArrangedSubview(body)
        textCol.setHuggingPriority(.defaultLow, for: .horizontal)

        let openButton = NSButton(title: "Open", target: self, action: #selector(openHost(_:)))
        openButton.bezelStyle = .rounded
        openButton.controlSize = .small
        openButton.tag = idx
        openButton.isEnabled = !ping.hostApp.isEmpty
        openButton.toolTip = ping.hostApp.isEmpty ? "No host app detected" : "Activate \(ping.hostApp)"
        openButton.setContentHuggingPriority(.required, for: .horizontal)

        let xButton = NSButton(title: "✕", target: self, action: #selector(removeRow(_:)))
        xButton.bezelStyle = .rounded
        xButton.controlSize = .small
        xButton.tag = idx
        xButton.toolTip = "Remove this ping"
        xButton.setContentHuggingPriority(.required, for: .horizontal)

        row.addArrangedSubview(textCol)
        row.addArrangedSubview(openButton)
        row.addArrangedSubview(xButton)
        return row
    }

    private func formatTime(_ tsString: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: tsString) else { return "" }
        let formatter = DateFormatter()
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "MMM d HH:mm"
        }
        return formatter.string(from: date)
    }

    @objc private func removeRow(_ sender: NSButton) {
        let idx = sender.tag
        guard idx < pings.count else { return }
        pings.remove(at: idx)
        rebuild()
    }

    @objc private func openHost(_ sender: NSButton) {
        guard sender.tag < pings.count else { return }
        let name = pings[sender.tag].hostApp
        guard !name.isEmpty else { return }
        // ping.sh extracts the bundle directory name via lsof (e.g. "Visual
        // Studio Code"), which is reliable but doesn't always match
        // localizedName (VS Code reports "Code"). Match either.
        let app = NSWorkspace.shared.runningApplications.first { running in
            if running.localizedName == name { return true }
            if let bundleName = running.bundleURL?.deletingPathExtension().lastPathComponent,
               bundleName == name {
                return true
            }
            return false
        }
        guard let target = app else { return }

        // Use the agent's cwd basename as a title hint so we pick the right
        // window when the host app has many open (e.g. multiple VS Code
        // workspaces — all owned by one PID).
        let cwd = pings[sender.tag].cwd
        let titleHint = (cwd as NSString).lastPathComponent
        SpaceMover.navigateToSpaceOf(target.processIdentifier, titleHint: titleHint)

        target.activate()
    }

    override func mouseEntered(with event: NSEvent) {
        // Cancel pending auto-hide while the cursor is over the popover.
        hideTimer?.invalidate()
        hideTimer = nil
    }

    override func mouseExited(with event: NSEvent) {
        scheduleAutoHide()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Install a tracking area covering the entire content view so we can
        // pause/resume auto-hide while the user hovers.
        let opts: NSTrackingArea.Options = [.activeAlways, .inVisibleRect, .mouseEnteredAndExited]
        let area = NSTrackingArea(rect: .zero, options: opts, owner: self, userInfo: nil)
        view.addTrackingArea(area)
    }
}
