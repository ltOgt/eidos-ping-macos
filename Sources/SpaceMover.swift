import Foundation
import CoreGraphics
import ApplicationServices

// Private CGS bindings used to navigate between virtual Spaces. macOS has no
// public API for this; these symbols are stable across recent macOS releases
// and are also used by yabai, AltTab, etc.
//
// We don't try to MOVE another app's window onto the current Space —
// CGSMoveWindowsToManagedSpace is silently no-op'd by SIP for cross-process
// windows. Instead we look up which Space the host app's window is on, and
// switch the user TO that Space (the same thing macOS does internally when
// "When switching to an application, switch to a Space with open windows" is
// enabled — but driven explicitly by the click rather than by every cmd-tab).

@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSGetActiveSpace")
private func CGSGetActiveSpace(_ cid: Int32) -> UInt64

@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ cid: Int32, _ mask: Int32, _ wids: CFArray) -> CFArray

@_silgen_name("CGSCopyManagedDisplayForSpace")
private func CGSCopyManagedDisplayForSpace(_ cid: Int32, _ space: UInt64) -> CFString

@_silgen_name("CGSManagedDisplaySetCurrentSpace")
private func CGSManagedDisplaySetCurrentSpace(_ cid: Int32, _ display: CFString, _ space: UInt64)

@_silgen_name("CGSShowSpaces")
private func CGSShowSpaces(_ cid: Int32, _ spaces: CFArray)

@_silgen_name("CGSHideSpaces")
private func CGSHideSpaces(_ cid: Int32, _ spaces: CFArray)

@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ cid: Int32) -> CFArray

enum SpaceMover {
    struct Result {
        var foundWindow: Bool
        var spaces: [UInt64]
        var activeSpace: UInt64
        var targetSpace: UInt64
        var switched: Bool
        var alreadyThere: Bool
        var titles: [String] = []
        var hintedWid: CGWindowID = 0
    }

    /// Find a normal-layer window owned by `pid` (preferring one whose title
    /// contains `titleHint`), look up which Space it's on, and switch the
    /// user to that Space (no-op if already there).
    @discardableResult
    static func navigateToSpaceOf(_ pid: pid_t, titleHint: String = "") -> Result {
        var result = Result(foundWindow: false, spaces: [], activeSpace: 0, targetSpace: 0, switched: false, alreadyThere: false)

        guard let info = CGWindowListCopyWindowInfo([], kCGNullWindowID) as? [[String: Any]] else {
            return result
        }
        var wids: [CGWindowID] = []
        var hintedWid: CGWindowID? = nil
        var seenTitles: [String] = []
        for entry in info {
            guard let owner = entry[kCGWindowOwnerPID as String] as? pid_t, owner == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let wid = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            wids.append(wid)
            let name = entry[kCGWindowName as String] as? String ?? ""
            seenTitles.append(name)
            if hintedWid == nil, !titleHint.isEmpty, !name.isEmpty,
               name.localizedCaseInsensitiveContains(titleHint) {
                hintedWid = wid
            }
        }
        result.titles = seenTitles
        result.hintedWid = hintedWid ?? 0
        guard !wids.isEmpty else { return result }
        result.foundWindow = true
        // Prefer the window whose title matches the hint; fall back to the
        // first window of the app if no title matched.
        let primaryWids: [CGWindowID] = hintedWid.map { [$0] } ?? wids
        let lookupWids = primaryWids

        let cid = CGSMainConnectionID()
        result.activeSpace = CGSGetActiveSpace(cid)

        // kCGSAllSpacesMask = 7
        let spacesCF = CGSCopySpacesForWindows(cid, 7, lookupWids as CFArray) as NSArray
        let spaces: [UInt64] = spacesCF.compactMap { ($0 as? NSNumber)?.uint64Value }
        result.spaces = spaces
        guard let targetSpace = spaces.first else { return result }
        result.targetSpace = targetSpace

        if targetSpace == result.activeSpace {
            result.alreadyThere = true
            return result
        }

        // Direct CGS Space switch is blocked by SIP on cross-process windows
        // (does a visual shimmer that snaps back). Instead, simulate the
        // user's own keyboard shortcut for Space navigation — that goes
        // through macOS's actual Mission Control path and produces a real,
        // committed switch.
        let direction = directionFromActiveToTarget(activeSpace: result.activeSpace, targetSpace: targetSpace, cid: cid)
        if direction != 0 {
            postSpaceSwitchKeys(steps: direction)
            result.switched = true
        }
        return result
    }

    /// Returns the signed step count from the active Space to the target Space
    /// in the user's primary-display Space order. Positive = step right,
    /// negative = step left, 0 if not found / same.
    private static func directionFromActiveToTarget(activeSpace: UInt64, targetSpace: UInt64, cid: Int32) -> Int {
        let displays = CGSCopyManagedDisplaySpaces(cid) as NSArray
        for displayEntry in displays {
            guard let dict = displayEntry as? NSDictionary,
                  let spacesAny = dict["Spaces"] as? NSArray else { continue }
            var ids: [UInt64] = []
            for s in spacesAny {
                if let sd = s as? NSDictionary {
                    if let n = sd["id64"] as? NSNumber {
                        ids.append(n.uint64Value)
                    } else if let n = sd["ManagedSpaceID"] as? NSNumber {
                        ids.append(n.uint64Value)
                    }
                }
            }
            if let cur = ids.firstIndex(of: activeSpace), let tgt = ids.firstIndex(of: targetSpace) {
                return tgt - cur
            }
        }
        return 0
    }

    private struct Shortcut {
        let virtualKey: UInt16
        let flags: CGEventFlags
    }

    /// Read the user's Space-switch shortcuts from Apple's symbolic hotkeys
    /// plist (Mission Control entries 79=left, 81=right). Falls back to the
    /// macOS default of Ctrl+Left / Ctrl+Right if the plist is missing or
    /// the user has disabled the shortcuts.
    private static func loadSpaceShortcuts() -> (left: Shortcut, right: Shortcut) {
        var left = Shortcut(virtualKey: 0x7B, flags: .maskControl)
        var right = Shortcut(virtualKey: 0x7C, flags: .maskControl)

        let path = NSString(string: "~/Library/Preferences/com.apple.symbolichotkeys.plist").expandingTildeInPath
        guard let plist = NSDictionary(contentsOfFile: path),
              let hotkeys = plist["AppleSymbolicHotKeys"] as? NSDictionary else {
            return (left, right)
        }

        func parse(_ id: String) -> Shortcut? {
            guard let entry = hotkeys[id] as? NSDictionary,
                  let enabled = entry["enabled"] as? Bool, enabled,
                  let value = entry["value"] as? NSDictionary,
                  let params = value["parameters"] as? [NSNumber], params.count >= 3 else {
                return nil
            }
            // params[1] is the virtual key code, params[2] is a modifier
            // bitmask matching NSEventModifierFlags / CGEventFlags raw values.
            let virtualKey = UInt16(truncating: params[1])
            // cmd | alt | ctrl | shift | fn — arrow-key shortcuts include
            // the Function flag (0x800000) and posting it back is a no-op if
            // not needed but matches what macOS expects for some bindings.
            let modMask: Int = 0x100000 | 0x80000 | 0x40000 | 0x20000 | 0x800000
            let flags = CGEventFlags(rawValue: UInt64(params[2].intValue & modMask))
            return Shortcut(virtualKey: virtualKey, flags: flags)
        }

        if let l = parse("79") { left = l }
        if let r = parse("81") { right = r }
        return (left, right)
    }

    /// Simulate `|steps|` presses of the user's Space-switch shortcut.
    /// Requires Accessibility permission. Fires events in rapid succession with
    /// a small inter-event gap — this mimics manual key-mashing, where macOS
    /// coalesces intermediate animation transitions and only settles on the
    /// final Space.
    private static func postSpaceSwitchKeys(steps: Int) {
        let (left, right) = loadSpaceShortcuts()
        let shortcut = steps > 0 ? right : left
        let count = abs(steps)
        let src = CGEventSource(stateID: .hidSystemState)

        for _ in 0..<count {
            if let down = CGEvent(keyboardEventSource: src, virtualKey: shortcut.virtualKey, keyDown: true) {
                down.flags = shortcut.flags
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: src, virtualKey: shortcut.virtualKey, keyDown: false) {
                up.flags = shortcut.flags
                up.post(tap: .cghidEventTap)
            }
            // Tiny inter-event gap: enough for macOS to register discrete
            // presses (rather than coalesce as auto-repeat) but short enough
            // that the WindowServer skips intermediate Space animations.
            Thread.sleep(forTimeInterval: 0.03)
        }
    }
}
