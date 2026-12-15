import AppKit
import ApplicationServices

// MARK: - Finding Save dialogs

final class FilePanel {
    let pid: pid_t
    let app: AXUIElement
    let element: AXUIElement      // the dialog window or sheet
    var popup: AXUIElement?       // the folder pop-up ("SRT ⌃⌄" in the toolbar, or "Where:")
    var filenameField: AXUIElement?
    var filename: String?
    var filenameEditable = false
    var popupValue: String?
    var path: String?             // current folder, nil when unknown
    /// Window-server id of the window (nil if it couldn't be matched; then Accessibility is used).
    var windowID: CGWindowID?
    var frame: CGRect?            // last known frame, Accessibility (top-left) coordinates
    /// Save/Cancel button frames, read once in the background so a click can hide the bar on
    /// mouse-down without waiting for an Accessibility hit test.
    var buttonFrames: [CGRect] = []
    /// Captured while classifying, so logging never needs another round trip to the app.
    var identifier: String?
    var popupWatched = false

    init(pid: pid_t, app: AXUIElement, element: AXUIElement) {
        self.pid = pid; self.app = app; self.element = element
    }
}

enum SaveDialogFinder {
    static let saveButtons: Set<String> = ["Save", "Export", "Save As", "Download", "Move", "Copy", "Create"]

    /// The Save dialog of app `pid`, if one is showing.
    static func find(pid: pid_t) -> FilePanel? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(Timing.appAXTimeout))
        var seen = [AXUIElement]()
        func consider(_ e: AXUIElement) -> FilePanel? {
            if seen.contains(where: { CFEqual($0, e) }) { return nil }
            seen.append(e)
            guard let c = classify(e), c.kind == "save" else { return nil }
            let p = FilePanel(pid: pid, app: app, element: e)
            p.identifier = c.identifier
            return p
        }
        let focusedWindow = AX.element(app, kAXFocusedWindowAttribute)
        if let fw = focusedWindow, let p = consider(fw) { return p }
        // A Save sheet holds the keyboard focus. Walking up from the focused control reaches it
        // in a handful of calls — much cheaper than scanning every window and child in a busy app.
        if let f = AX.element(app, kAXFocusedUIElementAttribute) {
            for a in [kAXWindowAttribute, kAXTopLevelUIElementAttribute] {
                if let w = AX.element(f, a), let p = consider(w) { return p }
            }
        }
        for w in AX.elements(app, kAXWindowsAttribute).prefix(10) {
            let d = AX.multi(w, [kAXCancelButtonAttribute])
            if d[kAXCancelButtonAttribute] != nil, let p = consider(w) { return p }
        }
        // Sheets of the focused window, when it is small enough to look through cheaply.
        if let fw = focusedWindow, AX.count(fw, kAXChildrenAttribute) <= 60 {
            for s in sheets(of: fw) { if let p = consider(s) { return p } }
        }
        return nil
    }

    static func sheets(of w: AXUIElement) -> [AXUIElement] {
        AX.children(w, limit: 80).filter { AX.string($0, kAXRoleAttribute) == "AXSheet" }
    }

    /// Finds the editable filename field in a Save dialog. Strong identifiers and filename
    /// labels win; ambiguous generic text fields are rejected rather than guessing at search.
    static func filenameField(in panel: AXUIElement) -> (element: AXUIElement, value: String)? {
        struct Candidate {
            let element: AXUIElement
            let value: String
            let score: Int
        }
        var candidates = [Candidate]()
        var budget = 500
        func walk(_ e: AXUIElement, depth: Int, context: String) {
            guard budget > 0, depth < 12 else { return }
            budget -= 1
            let names = [kAXRoleAttribute, kAXSubroleAttribute, "AXIdentifier", kAXTitleAttribute,
                         kAXDescriptionAttribute, kAXHelpAttribute, "AXLabel", "AXPlaceholderValue", kAXValueAttribute]
            let d = AX.multi(e, names)
            let role = d[kAXRoleAttribute] as? String ?? ""
            let metadata = ["AXIdentifier", kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, "AXLabel", "AXPlaceholderValue"]
                .compactMap { d[$0] as? String }.joined(separator: " ").lowercased()
            var siblingLabels = ""
            if role == "AXTextField", let parent = AX.element(e, kAXParentAttribute) {
                for sibling in AX.children(parent, limit: 20) where !CFEqual(sibling, e) {
                    let label = AX.multi(sibling, [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute])
                    if label[kAXRoleAttribute] as? String == "AXStaticText" {
                        siblingLabels += " " + [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                            .compactMap { label[$0] as? String }.joined(separator: " ").lowercased()
                    }
                }
            }
            let words = metadata + " " + siblingLabels + " " + context
            if role == "AXTextField", let value = d[kAXValueAttribute] as? String {
                let identifier = (d["AXIdentifier"] as? String ?? "").lowercased()
                // A strong identifier (declared by the dialog itself) outranks exclusion words
                // that merely appear in accumulated ancestor context ("location", "search", …).
                let strong = identifier.contains("filename") || identifier.contains("file-name")
                    || identifier.contains("save-panel-name") || identifier == "name" || identifier.hasSuffix(".name")
                let excluded = ["search", "spotlight", "go to", "location", "folder path", "path field"]
                if strong || !excluded.contains(where: { words.contains($0) }) {
                    var score = 0
                    if identifier.contains("filename") || identifier.contains("file-name") || identifier.contains("save-panel-name") { score += 100 }
                    if identifier == "name" || identifier.hasSuffix(".name") { score += 65 }
                    if ["filename", "file name", "save as", "name field"].contains(where: { (metadata + " " + siblingLabels).contains($0) }) { score += 50 }
                    if let frame = AX.frame(e), let parentFrame = AX.frame(panel) {
                        // Save name controls are generally in the upper part of the dialog.
                        let relativeY = (frame.midY - parentFrame.minY) / max(parentFrame.height, 1)
                        if relativeY < 0.45 { score += 8 }
                        else { score -= 10 }
                    }
                    candidates.append(Candidate(element: e, value: value, score: score))
                }
            }
            // File lists and the sidebar never hold the name field. On newer macOS every row's
            // name is an editable AXTextField: walking in would drown the real field among
            // look-alike candidates and use up the budget before reaching it.
            if ["AXOutline", "AXTable", "AXBrowser", "AXList", "AXGrid"].contains(role) { return }
            let nextContext = context + " " + metadata
            for child in AX.children(e, limit: 40) { walk(child, depth: depth + 1, context: nextContext) }
        }
        walk(panel, depth: 0, context: "")
        guard let best = candidates.max(by: { $0.score < $1.score }), best.score >= 8 else { return nil }
        // If the only evidence is generic geometry, require a single candidate.
        if best.score < 40 && candidates.count != 1 { return nil }
        return (best.element, best.value)
    }

    /// Returns "save" only when `e` looks like a Save dialog. The identifier is read in the same
    /// batch of attributes, so the caller gets it for logging without a second round trip.
    static func classify(_ e: AXUIElement) -> (kind: String, identifier: String)? {
        let d = AX.multi(e, [kAXRoleAttribute, "AXIdentifier", kAXCancelButtonAttribute, kAXDefaultButtonAttribute])
        let rawID = d["AXIdentifier"] as? String ?? ""
        let id = rawID.lowercased()
        if id.contains("save-panel") || id.contains("savepanel") { return ("save", rawID) }
        if id.contains("open-panel") || id.contains("openpanel") { return nil }
        // Every file dialog has a Cancel button; most windows don't, so this keeps the check cheap.
        guard let cancel = d[kAXCancelButtonAttribute], CFGetTypeID(cancel) == AXUIElementGetTypeID() else { return nil }
        var roles = Set<String>()
        var budget = 90
        _ = scanRoles(e, depth: 0, budget: &budget, into: &roles)
        let hasPopup = roles.contains("AXPopUpButton")
        let hasBrowser = roles.contains("AXSplitGroup") || roles.contains("AXBrowser") || roles.contains("AXOutline")
        var title = ""
        if let def = d[kAXDefaultButtonAttribute], CFGetTypeID(def) == AXUIElementGetTypeID() {
            title = AX.string(def as! AXUIElement, kAXTitleAttribute) ?? ""
        }
        if hasPopup && hasBrowser && saveButtons.contains(title) { return ("save", rawID) }
        // The small (collapsed) Save dialog: name field + "Where:" pop-up, no file list.
        if hasPopup && roles.contains("AXTextField") && saveButtons.contains(title) { return ("save", rawID) }
        return nil
    }

    /// Collects enough roles to recognise a Save panel, then stops. One batched call per node
    /// also lets us skip the sidebar (which lists folders from all over the disk) without extra
    /// round trips. The old version walked the whole tree — up to 220 AX calls in a busy app.
    @discardableResult
    private static func scanRoles(_ e: AXUIElement, depth: Int, budget: inout Int,
                                  into roles: inout Set<String>) -> Bool {
        guard depth < 6, budget > 0 else { return false }
        for c in AX.children(e, limit: 30) {
            guard budget > 0 else { return false }
            budget -= 1
            let d = AX.multi(c, [kAXRoleAttribute, "AXIdentifier", kAXDescriptionAttribute])
            let role = d[kAXRoleAttribute] as? String ?? ""
            let ident = (d["AXIdentifier"] as? String ?? "").lowercased()
            let desc = (d[kAXDescriptionAttribute] as? String ?? "").lowercased()
            if ident.contains("sidebar") || desc.contains("sidebar") { continue }
            if !role.isEmpty { roles.insert(role) }
            if roles.contains("AXPopUpButton"),
               roles.contains(where: { ["AXTextField", "AXBrowser", "AXOutline", "AXTable", "AXSplitGroup"].contains($0) }) {
                return true
            }
            if scanRoles(c, depth: depth + 1, budget: &budget, into: &roles) { return true }
        }
        return false
    }
}
