import AppKit
import ApplicationServices

// MARK: - Reading the dialog's current folder

struct LocationScan {
    var popups: [(element: AXUIElement, value: String, frame: CGRect?, nearSearch: Bool)] = []
    var urls: [URL] = []
    var document: URL?
}

enum Location {
    /// Test switch (defaults key `debugNoRowURLs`): pretend the file list reports no locations,
    /// as on some macOS versions, to exercise the Spotlight fallback.
    static var ignoreRowURLs = UserDefaults.standard.bool(forKey: Prefs.debugNoRowURLs)

    /// mdfind can be slow on a busy Mac. Cache answers briefly so repeated scans don't pile up.
    private static var spotlightCache: [String: (path: String?, at: Date)] = [:]

    /// Backup when the dialog's file list doesn't report file locations: ask Spotlight for folders
    /// with the name the dialog shows, and pick the likeliest. Never touches the dialog's app.
    static func spotlightFolder(named name: String, previous: String?) -> String? {
        let cacheKey = "\(name)|\(previous ?? "")"
        if let hit = spotlightCache[cacheKey], Date().timeIntervalSince(hit.at) < 15 { return hit.path }
        func finish(_ path: String?) -> String? {
            if spotlightCache.count > 60 { spotlightCache.removeAll() }
            spotlightCache[cacheKey] = (path, Date())
            return path
        }
        let quoted = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let query = "(kMDItemFSName == \"\(quoted)\" || kMDItemDisplayName == \"\(quoted)\") && kMDItemContentType == \"public.folder\""
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        task.arguments = [query]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return finish(nil) }
        let killer = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        killer.cancel()
        let home = NSHomeDirectory()
        let fm = FileManager.default
        let found = (String(data: data, encoding: .utf8) ?? "").split(separator: "\n").map(String.init).filter { p in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { return false }
            // Skip app internals, system and hidden places, caches and mirrored copies of other paths
            // (e.g. a video app's cache rebuilding /Users/… or /Volumes/… inside itself): a wrong
            // guess is worse than none. (Spotlight only shows Namae places it's allowed to see.)
            let lower = p.lowercased()
            let mirrored = p.components(separatedBy: "/Users/").count > 2 || (p.contains("/Volumes/") && !p.hasPrefix("/Volumes/"))
            return !p.contains(".app/") && !p.hasPrefix(home + "/Library/") && !p.hasPrefix("/System/")
                && !p.hasPrefix("/Library/") && !p.contains("/.") && !lower.contains("cache") && !mirrored
        }
        guard !found.isEmpty else { return finish(nil) }
        if found.count == 1 { return finish(found[0]) }
        // Several with that name: one next to where the dialog just was wins, then the most recently changed.
        if let prev = previous {
            if let child = found.first(where: { ($0 as NSString).deletingLastPathComponent == prev }) { return finish(child) }
            if let ancestor = found.first(where: { prev.hasPrefix($0 + "/") }) { return finish(ancestor) }
            if let sibling = found.first(where: { ($0 as NSString).deletingLastPathComponent == (prev as NSString).deletingLastPathComponent }) { return finish(sibling) }
        }
        // Otherwise the most "normal" one: no cache folders or mirrored copies of other paths,
        // shallow, in your home or on a drive; then the most recently changed.
        func penalty(_ p: String) -> Int {
            let parts = p.split(separator: "/").map { $0.lowercased() }
            var score = parts.count
            if parts.contains(where: { $0.contains("cache") }) { score += 20 }
            if p.components(separatedBy: "/Users/").count > 2 { score += 20 }   // e.g. a cache mirroring /Users/…
            if !p.hasPrefix(home + "/") && !p.hasPrefix("/Volumes/") { score += 5 }
            return score
        }
        func modified(_ p: String) -> Date { (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast }
        return finish(found.min { a, b in
            let pa = penalty(a), pb = penalty(b)
            return pa != pb ? pa < pb : modified(a) > modified(b)
        })
    }

    static let nodeAttrs = [kAXRoleAttribute, kAXSubroleAttribute, "AXIdentifier", "AXURL", "AXDocument", kAXDescriptionAttribute]

    /// Walks the window for the folder pop-up(s) and a few file rows. Stops as soon as a row's
    /// folder matches the name shown (`name`, or a pop-up's value), so it only asks what it needs.
    static func scan(_ panel: AXUIElement, name: String? = nil) -> LocationScan {
        var s = LocationScan()
        if let doc = AX.url(AX.attr(panel, "AXDocument")) { s.document = doc }
        var budget = 600
        var done = false
        walk(panel, depth: 0, budget: &budget, done: &done, name: name, into: &s)
        return s
    }

    /// True when this file URL lives in (or is) the folder called `name`.
    private static func belongs(_ u: URL, to name: String) -> Bool {
        let p = u.standardizedFileURL.path
        let parent = (p as NSString).deletingLastPathComponent
        let fm = FileManager.default
        return fm.displayName(atPath: parent) == name || (parent as NSString).lastPathComponent == name
    }

    /// Returns the node's subrole (so the parent can spot the search field without asking again).
    @discardableResult
    private static func walk(_ e: AXUIElement, depth: Int, budget: inout Int, done: inout Bool,
                             name: String?, into s: inout LocationScan) -> String {
        guard !done, depth < 28, budget > 0 else { return "" }
        budget -= 1
        let d = AX.multi(e, nodeAttrs)
        let role = d[kAXRoleAttribute] as? String ?? ""
        let subrole = d[kAXSubroleAttribute] as? String ?? ""
        let ident = (d["AXIdentifier"] as? String ?? "").lowercased()
        let desc = (d[kAXDescriptionAttribute] as? String ?? "").lowercased()
        // The sidebar lists favourites from all over the disk; they say nothing about the current folder.
        if ident.contains("sidebar") || desc == "sidebar" { return subrole }
        if !ignoreRowURLs, let u = AX.url(d["AXURL"]), u.isFileURL {
            s.urls.append(u)
            // With no expected name, a row can belong to any popup we happened to see first;
            // stopping there can hide the popup folderPopup() actually picks.
            if let name, belongs(u, to: name) { done = true; return subrole }
        }
        if let u = AX.url(d["AXDocument"]), u.isFileURL, s.document == nil { s.document = u }
        if role == "AXPopUpButton" {
            if let v = AX.string(e, kAXValueAttribute), !v.isEmpty {
                s.popups.append((e, v, AX.frame(e), false))
            }
            return subrole
        }
        // Long lists: the first rows and the selected ones are enough to know the folder.
        let n = AX.count(e, kAXChildrenAttribute)
        if n == 0 { return subrole }
        var kids: [AXUIElement]
        if n > 40 {
            kids = AX.children(e, limit: 6)
            kids += AX.elements(e, kAXSelectedRowsAttribute).prefix(4)
        } else {
            kids = AX.children(e, limit: 40)
        }
        let before = s.popups.count
        var hasSearch = false
        for c in kids {
            if walk(c, depth: depth + 1, budget: &budget, done: &done, name: name, into: &s) == "AXSearchField" { hasSearch = true }
            if done { break }
        }
        if hasSearch {
            for i in before..<s.popups.count { s.popups[i].nearSearch = true }
        }
        return subrole
    }

    /// The pop-up that names the current folder: the one beside the search field, else the topmost.
    static func folderPopup(_ s: LocationScan) -> (element: AXUIElement, value: String)? {
        if let p = s.popups.first(where: { $0.nearSearch }) { return (p.element, p.value) }
        let sorted = s.popups.sorted { ($0.frame?.minY ?? .greatestFiniteMagnitude) < ($1.frame?.minY ?? .greatestFiniteMagnitude) }
        return sorted.first.map { ($0.element, $0.value) }
    }

    /// Works out the folder path from what the dialog shows.
    static func resolve(name: String?, urls: [URL], document: URL?, previous: String?, recents: [String]) -> String? {
        let fm = FileManager.default
        func isDir(_ p: String) -> Bool { var b: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &b) && b.boolValue }
        func matches(_ p: String) -> Bool {
            guard let name else { return true }
            return fm.displayName(atPath: p) == name || (p as NSString).lastPathComponent == name
                || (p == "/" && name == fm.displayName(atPath: "/"))
        }
        if let doc = document?.path, isDir(doc), matches(doc) { return doc }

        // The folder the listed items live in comes first; a listed sub-folder with the same
        // name (e.g. Projects/Projects) only counts when the current folder is empty.
        var parents = [String](), listedFolders = [String]()
        for u in urls {
            let p = u.standardizedFileURL.path
            let parent = (p as NSString).deletingLastPathComponent
            if !parent.isEmpty { parents.append(parent) }
            if isDir(p) { listedFolders.append(p) }
        }
        let candidates = parents + listedFolders
        for group in [parents, listedFolders] {
            let good = group.filter { isDir($0) && matches($0) }
            if let best = good.max(by: { $0.count < $1.count }) { return best }
        }
        if name == nil, !candidates.isEmpty {
            // No name to check against: the folder most rows live in.
            let parents = urls.map { ($0.standardizedFileURL.path as NSString).deletingLastPathComponent }
            let counts = Dictionary(parents.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.max { $0.value < $1.value }?.key
        }
        guard let name else { return nil }
        // Empty folder or small dialog: guess from where we just were.
        if let prev = previous {
            if matches(prev) { return prev }      // same name as before: still there (not a same-name sub-folder)
            let child = (prev as NSString).appendingPathComponent(name)
            if isDir(child) { return child }
            var p = prev
            while p != "/" && !p.isEmpty {
                if matches(p) { return p }
                p = (p as NSString).deletingLastPathComponent
            }
            if matches("/") { return "/" }
        }
        let home = NSHomeDirectory()
        let known = recents + [home, home + "/Desktop", home + "/Documents", home + "/Downloads",
                               home + "/Movies", home + "/Music", home + "/Pictures", "/Applications"]
        return known.first { isDir($0) && matches($0) }
    }
}
