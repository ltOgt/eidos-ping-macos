---
tldr: A Swift menubar app aggregates pings from all sessions into a popover with click-to-refocus
---

# eidos-ping — Swift menubar aggregator

## Target

The eidos plugin's ping skill needs a visible, clickable surface that survives macOS's notification settings and supports refocus on click.
JXA + non-activating `NSPanel` couldn't deliver clicks through any of the standard AppKit pathways — so a compiled helper is the right tool.
A single long-running aggregator, not a one-shot popup per ping, lets multiple parallel sessions share one UI and gives the human a place to review missed pings.

## Behaviour

- A single `eidos-ping-app` process runs in the macOS menubar (`NSStatusItem`).
  - LSUIElement (set via `setActivationPolicy(.accessory)`): no Dock icon, no app switcher entry.
  - Lazy-launched by the eidos plugin's `scripts/ping.sh` on first ping; subsequent pings reuse the running instance.
  - Detected via `pgrep eidos-ping-app` — `ping.sh` only launches if not already running.
- Pings are written by `ping.sh` as one JSON record per line to `~/Library/Application Support/eidos/pings.jsonl`.
- The aggregator tails the queue file (DispatchSource on the file descriptor) and reacts to each new record.
- On a new ping:
  - A toast slides in under the menubar icon (just `agent` + `tldr`, ~3.5s).
  - The unread badge on the icon increments.
  - The new ping is added to the in-memory ring (newest first).
- The full popover opens only on icon click. Rows show `[name] type` (bold), `tldr`, `HH:mm` timestamp, and **Open** / **✕** buttons.
- Popover auto-hides after ~10s of no hover.
- Click an **Open** button → activates the host app and pulls you to the Space its window is on.
- macOS only.

## Design

### Queue Protocol

Path: `~/Library/Application Support/eidos/pings.jsonl`

Format: append-only JSON Lines, one record per ping:

```json
{"ts":"2026-04-30T12:34:56Z","name":"auth-refactor","type":"done","tldr":"fixed login flow","host_app":"Visual Studio Code","cwd":"/Users/me/projects/foo","source_pid":12345}
```

- `ts` — ISO 8601 timestamp the script wrote the record
- `name`, `type`, `tldr` — the three ping arguments
- `host_app` — bundle name from the `lsof -d txt` walk in `ping.sh` (e.g. `Visual Studio Code`)
- `cwd` — agent's working directory; used as a title hint to disambiguate multi-window apps
- `source_pid` — `$$` of the script process

The `ping.sh` script truncates the file when it exceeds 1000 records — keeps the on-disk archive bounded; the in-memory ring in the aggregator handles the visible history.

### Click-to-Refocus

`bundleURL.lastPathComponent` is matched in addition to `localizedName` because some apps differ between the two (VS Code's `localizedName` is `Code` but the bundle directory is `Visual Studio Code`).

When multiple windows of the host app exist, the agent's `cwd` basename is used as a title hint via `kCGWindowName` (which requires Screen Recording permission — see README).

`SpaceMover` finds the matched window's Space using `CGSCopySpacesForWindows`. If different from the active Space, it computes the signed step count using `CGSCopyManagedDisplaySpaces` (which lists the user's Spaces in display order) and posts that many Space-switch keystrokes — read from `~/Library/Preferences/com.apple.symbolichotkeys.plist` so the simulation matches whatever the user actually has bound. The keystroke approach went through several iterations:

1. Direct `CGSMoveWindowsToManagedSpace` — silently rejected by SIP for cross-process windows.
2. `CGSManagedDisplaySetCurrentSpace` (with `Show`/`Hide` siblings) — does a visual shimmer that snaps back; doesn't commit.
3. Posting Mission Control keystrokes — works reliably because the input traverses the actual macOS Mission Control path.

A 30 ms inter-event gap between keystrokes mimics manual key-mashing — macOS's WindowServer coalesces intermediate animations and settles only on the final Space.

### Build Model

- Sources: `Sources/*.swift` — `main.swift`, `AppDelegate.swift`, `PingStore.swift`, `MenuBarController.swift`, `SpaceMover.swift`, `Toast.swift`.
- Builder: `scripts/build.sh` runs `swiftc -O Sources/*.swift -o bin/eidos-ping-app`, then ad-hoc codesigns.
- Idempotent: skip rebuild if binary mtime is newer than every source file's mtime.
- Ad-hoc codesigning is critical so the binary's identity survives rebuilds — otherwise macOS treats every rebuild as a new app and invalidates Accessibility / Screen Recording permissions.

### Source Layout

```
Sources/
  main.swift              # NSApplication setup, .accessory policy
  AppDelegate.swift       # status item + popover + toast wiring
  PingStore.swift         # queue tail + parse
  MenuBarController.swift # popover view + auto-hide + badge
  SpaceMover.swift        # Space lookup + Mission Control keystrokes
  Toast.swift             # under-icon transient panel
scripts/
  build.sh                # swiftc wrapper, idempotent, ad-hoc sign
bin/eidos-ping-app        # built artifact, .gitignore'd
```

## Verification

- Single session: `/eidos:ping foo done test` → JSONL record appended, toast briefly appears under the menubar icon, badge increments to `• 1`.
- Click icon → popover lists recent pings with `HH:mm` timestamps.
- Click **Open** → host app activates and the user lands on the Space that window is on (without changing the user's macOS auto-switch setting).
- ✕ button → row removed, popover height shrinks.
- Two parallel sessions ping concurrently → both appear as separate rows; each Open targets the right window via title hint matching.
- Aggregator killed and re-launched by the next ping → seed reads recent records from the JSONL so missed pings are still visible on icon click.

## Friction

- macOS ships the **Move left/right a space** shortcuts disabled by default (System Settings → Keyboard → Keyboard Shortcuts → Mission Control). Without them enabled, the simulated keystroke is silently dropped. Documented in the README; the app reads the user's actual binding so any chosen key combination works once the shortcuts are toggled on.

- Requires Xcode Command Line Tools for `swiftc`. No CLT → no build → graceful degradation: `ping.sh` still appends JSONL and fires Notification Center entries, just no menubar UI.
- Two permission prompts on first run (Accessibility, Screen Recording). Ad-hoc codesigning preserves the grant across rebuilds; a fresh-build-with-different-flags can still invalidate.
- Single shared aggregator: a crash takes down all sessions' UI until the next ping re-spawns it.

## Future

- Per-session filter (use `source_pid` to scope the popover to one session's pings)
- Configurable retention / popover size via env or config
- Notification grouping / collapsing for repeated pings from the same agent
- Linux equivalent — could share the queue protocol, different UI tech (libnotify-actions or a small GTK helper)
