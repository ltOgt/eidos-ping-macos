# eidos-ping (macOS)

Menubar app that aggregates pings from one or more Claude Code sessions running with the [eidos](https://github.com/agenticnotetaking/eidos) plugin and surfaces them as toasts plus a clickable popover. macOS-only.

## What it does

- Tails `~/Library/Application Support/eidos/pings.jsonl` (written by `eidos`'s `/eidos:ping` skill).
- For each new ping: shows a small toast under the menubar icon, increments an unread badge.
- Click the menubar icon to open a popover listing the most recent pings (default: last 8) with timestamps.
- Each row has an **Open** button that activates the agent's host app — and pulls you to the Space its window is on, regardless of macOS's "switch to a Space with open windows" setting.
- An **✕** button on each row removes that ping from the visible ring.

## Build

```
bash scripts/build.sh
```

Requires `swiftc` (ships with Xcode Command Line Tools — install via `xcode-select --install` if missing). Output: `bin/eidos-ping-app`. The build script ad-hoc codesigns the binary so macOS keeps the same identity across rebuilds (otherwise granted permissions invalidate every time).

## macOS permissions (one-time)

On first launch you'll get prompts for two permissions:

1. **Accessibility** — for posting the keyboard shortcut that switches Spaces (so clicking *Open* can navigate you across virtual desktops).
2. **Screen & System Audio Recording** — for `kCGWindowName` to return cross-Space window titles, used to pick the right window when the host app has multiple (e.g. several VS Code workspaces).

System Settings → Privacy & Security → grant access to `eidos-ping-app` under both sections. If you rebuild a non-codesigned version, macOS may ask again; the build script's ad-hoc codesign is what stops that.

## macOS Space-switch shortcut (one-time)

Clicking *Open* navigates you to the Space the host window is on by simulating your **Move left/right a space** Mission Control keystroke. macOS ships this shortcut **disabled by default**, so even though it has a key binding assigned (e.g. `⌃←` / `⌃→`), nothing happens until you flip the toggle.

System Settings → Keyboard → Keyboard Shortcuts → Mission Control → enable both:
- **Move left a space**
- **Move right a space**

You don't have to use the default binding — change either to whatever you like (`⌥⌘←` / `⌥⌘→`, etc.). The app reads your actual binding from `~/Library/Preferences/com.apple.symbolichotkeys.plist` at click time, so it always tracks whatever you have configured. No restart needed when you change it.

If both shortcuts are disabled, *Open* will still activate the host app but won't change Spaces.

## Wiring it up to eidos

In your project's `.eidos-config.yaml` set the binary path:

```yaml
ping_macos: /Users/you/repos/eidos-ping/bin/eidos-ping-app
```

When `ping_macos` is empty (the default), `/eidos:ping` is a silent no-op — Linux/Windows and uninterested macOS users aren't burdened. With it set, every `/eidos:ping` writes a JSONL record to the queue and lazy-launches this aggregator if it isn't already running.

## Architecture sketch

```
ping.sh (eidos plugin)
  → write JSONL record to ~/Library/Application Support/eidos/pings.jsonl
  → if ping_macos set and binary exists: launch eidos-ping-app if not already running

eidos-ping-app
  ├─ PingStore       — DispatchSource tail of the JSONL queue
  ├─ MenuBarController — popover with rows, badge, auto-hide
  ├─ Toast           — transient under-icon notification
  ├─ SpaceMover      — finds host app's window, simulates user's Space-switch shortcut
  └─ AppDelegate     — wires the above to NSStatusItem
```

See [SPEC.md](SPEC.md) for design rationale.
