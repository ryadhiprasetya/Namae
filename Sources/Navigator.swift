import AppKit
import ApplicationServices

// Moves a Save dialog to a folder using the dialog's own visible controls only —
// no Go to Folder sheet is ever opened.

enum Keys {
    static let up: CGKeyCode = 126
    static let ret: CGKeyCode = 36
    static let escape: CGKeyCode = 53
    /// A throw-away keystroke pair (space + delete) ends an edit through the app's own field
    /// editor without changing the text. Used to commit an AX-written filename to a Save dialog.
    static let right: CGKeyCode = 124
    static let space: CGKeyCode = 49
    static let delete: CGKeyCode = 51

    static func post(_ key: CGKeyCode, flags: CGEventFlags = [], to pid: pid_t?) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        if let pid {
            down.postToPid(pid); usleep(4_000); up.postToPid(pid)
        } else {
            down.post(tap: .cghidEventTap); usleep(4_000); up.post(tap: .cghidEventTap)
        }
    }

    /// Real mouse clicks at a Quartz (top-left origin) point. Used to double-click a file row
    /// when AccessibilityPress alone only selects it.
    static func click(at point: CGPoint, count: Int = 1) {
        let source = CGEventSource(stateID: .hidSystemState)
        for _ in 0..<count {
            guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                     mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                                   mouseCursorPosition: point, mouseButton: .left) else { return }
            down.post(tap: .cghidEventTap)
            usleep(35_000)
            up.post(tap: .cghidEventTap)
            if count > 1 { usleep(70_000) }
        }
    }

}

enum Navigator {
    private static let queue = DispatchQueue(label: "Namae.navigate")

    static func describe(_ e: AXUIElement?) -> String {
        guard let e else { return "none" }
        let d = AX.multi(e, [kAXRoleAttribute, kAXSubroleAttribute, "AXIdentifier", kAXDescriptionAttribute])
        return [kAXRoleAttribute, kAXSubroleAttribute, "AXIdentifier", kAXDescriptionAttribute]
            .compactMap { d[$0] as? String }.filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// How many ⌘↑ presses reach `target` from the current folder, if it is an ancestor.
    /// Path bar segments are always ancestors, so this avoids any extra window entirely.
    static func ancestorSteps(from current: String?, to target: String) -> Int? {
        guard let current else { return nil }
        let from = (current as NSString).standardizingPath
        let to = (target as NSString).standardizingPath
        if from == to { return 0 }
        if to == "/" { return from.split(separator: "/", omittingEmptySubsequences: true).count }
        guard from.hasPrefix(to + "/") else { return nil }
        let rest = String(from.dropFirst(to.count + 1))
        return rest.split(separator: "/", omittingEmptySubsequences: true).count
    }

    /// A sidebar row pointing at `target`, if the dialog shows one. Pressing it navigates
    /// without opening a sheet. Nil means there is no such row.
    private static func sidebarRow(for target: String, in panel: AXUIElement) -> AXUIElement? {
        let wanted = ((target as NSString).standardizingPath as NSString).resolvingSymlinksInPath
        let attrs = [kAXRoleAttribute, "AXIdentifier", kAXDescriptionAttribute, "AXURL", kAXTitleAttribute]
        var found: AXUIElement?
        var budget = 700
        func walk(_ e: AXUIElement, depth: Int, inSidebar: Bool) {
            guard found == nil, depth < 24, budget > 0 else { return }
            budget -= 1
            let d = AX.multi(e, attrs)
            let ident = (d["AXIdentifier"] as? String ?? "").lowercased()
            let desc = (d[kAXDescriptionAttribute] as? String ?? "").lowercased()
            let sidebar = inSidebar || ident.contains("sidebar") || desc.contains("sidebar")
            if sidebar, let u = AX.url(d["AXURL"]), u.isFileURL,
               (u.standardizedFileURL.path as NSString).resolvingSymlinksInPath == wanted {
                // The URL often sits on a cell; press its row instead when possible.
                var node = e
                for _ in 0..<5 {
                    if (AX.string(node, kAXRoleAttribute) ?? "") == "AXRow" { found = node; return }
                    guard let parent = AX.element(node, kAXParentAttribute) else { break }
                    node = parent
                }
                found = e
                return
            }
            for child in AX.children(e, limit: 40) { walk(child, depth: depth + 1, inSidebar: sidebar) }
        }
        walk(panel, depth: 0, inSidebar: false)
        return found
    }

    /// A file-list row for `target`. Prefers a row carrying the exact file URL; falls back to
    /// a row whose title is the folder name. Long lists include selected rows, and sidebar
    /// subtrees are skipped because they were already tried separately.
    private static func folderRow(for target: String, in panel: AXUIElement) -> AXUIElement? {
        let wanted = ((target as NSString).standardizingPath as NSString).resolvingSymlinksInPath
        let targetName = FileManager.default.displayName(atPath: target)
        let attrs = [kAXRoleAttribute, kAXSubroleAttribute, "AXIdentifier", kAXDescriptionAttribute,
                     "AXURL", kAXTitleAttribute, kAXValueAttribute]
        var found: AXUIElement?
        var nameMatch: AXUIElement?
        var budget = 1200

        func enclosingRow(_ e: AXUIElement) -> AXUIElement {
            var node = e
            for _ in 0..<8 {
                let role = AX.string(node, kAXRoleAttribute) ?? ""
                if ["AXRow", "AXCell", "AXOutlineRow"].contains(role) { return node }
                guard let parent = AX.element(node, kAXParentAttribute) else { break }
                node = parent
            }
            return e
        }

        func walk(_ e: AXUIElement, depth: Int) {
            guard found == nil, depth < 28, budget > 0 else { return }
            budget -= 1
            let d = AX.multi(e, attrs)
            let ident = (d["AXIdentifier"] as? String ?? "").lowercased()
            let desc = (d[kAXDescriptionAttribute] as? String ?? "").lowercased()
            if ident.contains("sidebar") || desc.contains("sidebar") { return }

            if let u = AX.url(d["AXURL"]), u.isFileURL,
               (u.standardizedFileURL.path as NSString).resolvingSymlinksInPath == wanted {
                found = enclosingRow(e)
                return
            }
            if nameMatch == nil {
                let role = d[kAXRoleAttribute] as? String ?? ""
                let title = (d[kAXTitleAttribute] as? String) ?? (d[kAXValueAttribute] as? String) ?? ""
                if ["AXRow", "AXOutlineRow", "AXCell"].contains(role),
                   title == targetName || (title as NSString).lastPathComponent == targetName {
                    nameMatch = enclosingRow(e)
                }
            }

            let role = d[kAXRoleAttribute] as? String ?? ""
            let isList = ["AXOutline", "AXTable", "AXBrowser", "AXScrollArea", "AXList"].contains(role)
            var kids = AX.children(e, limit: isList ? 200 : 40)
            if isList {
                for selected in AX.elements(e, kAXSelectedRowsAttribute).prefix(8)
                where !kids.contains(where: { CFEqual($0, selected) }) {
                    kids.append(selected)
                }
            }
            for child in kids {
                walk(child, depth: depth + 1)
                if found != nil { return }
            }
        }
        walk(panel, depth: 0)
        return found ?? nameMatch
    }

    /// Calls `done` on the main thread with (success, note for the log).
    /// Keys go through the system like real typing (apps ignore shortcuts sent straight to them),
    /// so the dialog's app has to be in front; it is brought there first if needed.
    static func go(to path: String, panel: FilePanel,
                   done: @escaping (Bool, String) -> Void) {
        let app = panel.app, pid = panel.pid
        // Snapshot mutable panel state on the caller's thread (main); never read it off-queue.
        let previousPath = panel.path
        let popupElement = panel.popup
        queue.async {
            var notes = [String]()
            func finish(_ ok: Bool) {
                let text = notes.joined(separator: "; ")
                DispatchQueue.main.async { done(ok, text) }
            }
            func front() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
            func key(_ k: CGKeyCode, _ flags: CGEventFlags = []) { Keys.post(k, flags: flags, to: front() ? nil : pid) }

            let target = (path as NSString).standardizingPath
            let targetName = target == "/" ? FileManager.default.displayName(atPath: "/") : (target as NSString).lastPathComponent
            let previousName = previousPath.map { (($0 as NSString).standardizingPath as NSString).lastPathComponent }

            /// Confirms the destination from the dialog's own pop-up and file list.
            func reachedDestination(seconds: Double) -> Bool {
                let deadline = Date().addingTimeInterval(seconds)
                var lastLocationScan = Date.distantPast
                while Date() < deadline {
                    if !AX.isAlive(panel.element) {
                        notes.append("Save dialog closed while navigating")
                        return false
                    }
                    // The pop-up showing the target's name only proves arrival when we did not
                    // already start in a same-named folder — otherwise it may simply still be
                    // showing the folder we never left, and only the resolved path can tell.
                    if let value = popupElement.flatMap({ AX.string($0, kAXValueAttribute) }), value == targetName,
                       previousName != targetName {
                        notes.append("destination folder shown by dialog")
                        return true
                    }
                    if Date().timeIntervalSince(lastLocationScan) >= 0.7 {
                        lastLocationScan = Date()
                        let scan = Location.scan(panel.element, name: targetName)
                        let popup = Location.folderPopup(scan)
                        if popup?.value == targetName {
                            let resolved = Location.resolve(name: popup?.value, urls: scan.urls,
                                                            document: scan.document, previous: previousPath,
                                                            recents: [target])
                            if resolved == target {
                                notes.append("destination folder confirmed from dialog contents")
                                return true
                            }
                        }
                    }
                    usleep(150_000)
                }
                return false
            }

            if previousPath.map({ ($0 as NSString).standardizingPath == target }) == true {
                notes.append("already at destination")
                return finish(true)
            }

            // Also hands the keyboard back to the dialog if the path bar had it.
            let wasFront = front()
            _ = AX.set(app, kAXFrontmostAttribute, kCFBooleanTrue as CFTypeRef)
            for _ in 0..<15 where !front() { usleep(20_000) }
            if !wasFront { notes.append(front() ? "brought app to front" : "app not in front") }
            usleep(60_000)

            // Path bar clicks are ancestors: walk up with ⌘↑, no extra window at all.
            if let steps = ancestorSteps(from: previousPath, to: target), steps > 0 {
                for _ in 0..<steps { key(Keys.up, [.maskCommand]); usleep(150_000) }
                if reachedDestination(seconds:3) {
                    notes.append("went up \(steps) level(s) with ⌘↑")
                    return finish(true)
                }
                notes.append("⌘↑ did not reach the folder")
            }
            // Otherwise, a sidebar shortcut is also sheet-free.
            if let row = sidebarRow(for: target, in: panel.element) {
                let result = AXUIElementPerformAction(row, kAXPressAction as CFString)
                notes.append("sidebar row \(describe(row)) (\(result.rawValue))")
                if reachedDestination(seconds:3) { return finish(true) }
                notes.append("sidebar row did not reach the folder")
            }

            // The destination is usually visible in the file list. Press its row, then try
            // a real double-click — all without opening Go to Folder.
            if let row = folderRow(for: target, in: panel.element) {
                notes.append("file row \(describe(row))")
                if AX.isSettable(row, kAXSelectedAttribute) {
                    _ = AX.set(row, kAXSelectedAttribute, kCFBooleanTrue as CFTypeRef)
                }
                if AX.isSettable(row, kAXFocusedAttribute) {
                    _ = AX.set(row, kAXFocusedAttribute, kCFBooleanTrue as CFTypeRef)
                }
                let result = AXUIElementPerformAction(row, kAXPressAction as CFString)
                notes.append("file row press \(result.rawValue)")
                if reachedDestination(seconds:3) { return finish(true) }

                // A real double-click is what a person does; Return is deliberately avoided
                // because a still-focused name field would submit the dialog instead.
                if let frame = AX.frame(row), frame.width > 1, frame.height > 1 {
                    Keys.click(at: CGPoint(x: frame.midX, y: frame.midY), count: 2)
                    if reachedDestination(seconds:2) {
                        notes.append("file row double-click")
                        return finish(true)
                    }
                }
                notes.append("file row did not navigate")
            }

            notes.append("no visible control reaches \(target)")
            finish(false)
        }
    }
}
