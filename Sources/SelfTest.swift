import AppKit
import ApplicationServices

// Pure logic and filesystem checks used by the --selftest command.

func selfTest() -> Bool {
    var ok = true
    func check(_ cond: Bool, _ what: String) { if !cond { ok = false; print("FAIL: \(what)") } }
    let home = NSHomeDirectory()

    let crumbs = PathBarTrail.items(for: home + "/Desktop")
    check(crumbs.first?.path == "/" && crumbs.last?.path == home + "/Desktop", "path bar ends")
    check(crumbs.last?.title == FileManager.default.displayName(atPath: home + "/Desktop"), "path bar display name")
    check(PathBarTrail.items(for: "/").count == 1, "path bar root")
    check(PathBarTrail.items(for: nil).isEmpty, "path bar nil")
    let volume = PathBarTrail.items(for: "/Volumes/Passport/Movies/Film")
    check(volume.first?.path == "/Volumes/Passport", "path bar starts at volume")
    check(volume.count == 3 && volume.last?.path == "/Volumes/Passport/Movies/Film", "path bar volume trail")
    check(!volume.contains { $0.path == "/" || $0.path == "/Volumes" }, "path bar hides Macintosh HD and Volumes")
    check(Navigator.ancestorSteps(from: "/Users/x/Desktop", to: "/Users/x") == 1, "go up one")
    check(Navigator.ancestorSteps(from: "/Users/x/Desktop", to: "/Users") == 2, "go up two")
    check(Navigator.ancestorSteps(from: "/Users/x/Desktop", to: "/") == 3, "go up root")
    check(Navigator.ancestorSteps(from: "/Users/x/Desktop", to: "/tmp") == nil, "not an ancestor")
    check(Navigator.ancestorSteps(from: "/Users/x", to: "/Users/x") == 0, "already there")
    check(FilenameEdit.restoringName(authored: "Project.pdf", after: "Old.pdf") == "Project.pdf",
          "restore authored name after dialog rewrites it")
    check(FilenameEdit.restoringName(authored: "Project.pdf", after: "Old.ai") == "Project.ai",
          "restore keeps the newly chosen extension")
    check(FilenameEdit.restoringName(authored: "Final v2.ai", after: "Old.ai") == "Final v2.ai",
          "restore handles spaces")
    check(FilenameEdit.restoringName(authored: "P.Z.pdf", after: "Old.ai") == "P.Z.ai",
          "restore keeps every dot in the base name")
    check(FilenameEdit.restoringName(authored: "Project.pdf", after: "Project.ai") == nil,
          "extension-only change is a normalisation, not a rewrite")
    check(FilenameEdit.restoringName(authored: "Project.pdf", after: "Project.pdf") == nil,
          "unchanged filename needs no restore")
    check(FilenameEdit.restoringName(authored: "Project", after: "Old.ai") == "Project.ai",
          "restore adds extension when authored had none")
    check(UpdateVersion.isNewer("1.2.0", than: "1.1.1"), "update newer minor")
    check(!UpdateVersion.isNewer("v1.1.1", than: "1.1.1"), "update same version with v prefix")
    check(!UpdateVersion.isNewer("1.1", than: "1.1.0"), "update equal with different lengths")
    check(UpdateVersion.isNewer("1.10.0", than: "1.9.9"), "update numeric compare not lexicographic")
    check(!UpdateVersion.isNewer("1.1.2", than: "1.1.10"), "update older patch")
    check(UpdateVersion.normalized(" V2.0.1 ") == "2.0.1", "update version normalization")
    let releaseJSON = Data(#"{"tag_name":"v1.2.0","html_url":"https://example.test/releases/v1.2.0","assets":[{"name":"notes.txt","browser_download_url":"https://example.test/notes.txt"},{"name":"Namae-1.2.0.dmg","browser_download_url":"https://example.test/Namae-1.2.0.dmg"}]}"#.utf8)
    let decodedRelease = try? JSONDecoder().decode(GitHubRelease.self, from: releaseJSON)
    check(decodedRelease?.tagName == "v1.2.0", "release tag decodes")
    check(decodedRelease?.downloadURLString == "https://example.test/Namae-1.2.0.dmg", "release prefers dmg asset")
    let noAssetJSON = Data(#"{"tag_name":"v1.2.0","html_url":"https://example.test/releases","assets":[]}"#.utf8)
    check((try? JSONDecoder().decode(GitHubRelease.self, from: noAssetJSON))?.downloadURLString == "https://example.test/releases",
          "release falls back to page url")
    let wrapFont = NSFont.systemFont(ofSize: 13)
    check(FilenameLayout.lineCount(text: "", font: wrapFont, width: 300) == 1, "wrap empty is one line")
    check(FilenameLayout.lineCount(text: "Short.pdf", font: wrapFont, width: 300) == 1, "wrap short name")
    check(FilenameLayout.lineCount(text: "A very long filename that certainly does not fit inside a narrow save dialog field at all.pdf",
                                   font: wrapFont, width: 300) == 2, "wrap long name at 300")
    check(FilenameLayout.lineCount(text: "A very long filename that certainly does not fit inside a narrow save dialog field at all.pdf",
                                   font: wrapFont, width: 180) == 4, "wrap long name at 180")
    check(FilenameLayout.lineCount(text: "AveryLongFileNameWithoutAnySpacesWhatsoever_2026-12-09_FinalVersion.pdf",
                                   font: wrapFont, width: 300) == 2, "wrap long single word")
    check(FilenameLayout.lineCount(text: String(repeating: "LongFileNameWithoutSpaces", count: 8) + ".pdf",
                                   font: wrapFont, width: 300) == 5, "wrap very long single word")
    // Boundary: a 300pt panel leaves 270pt of real text width in the field editor.
    check(FilenameLayout.lineCount(text: "A very long filename that certainly does not fit inside a narrow save dialog field at all.pdf",
                                   font: wrapFont, width: 270) == 2, "wrap at real editor width 270")
    check(FilenameLayout.lineCount(text: "Short.pdf", font: wrapFont, width: 0) == 1, "wrap zero width")
    check(FilenameLayout.rowHeight(lines: 1, font: wrapFont, singleLine: Bar.filenameRowHeight) == Bar.filenameRowHeight,
          "wrapped row keeps single-line height")
    check(FilenameLayout.rowHeight(lines: 3, font: wrapFont, singleLine: Bar.filenameRowHeight)
          > FilenameLayout.rowHeight(lines: 2, font: wrapFont, singleLine: Bar.filenameRowHeight)
          && FilenameLayout.rowHeight(lines: 2, font: wrapFont, singleLine: Bar.filenameRowHeight) > Bar.filenameRowHeight,
          "wrapped row grows per line")

    let tmp = NSTemporaryDirectory() + "Namae-test-\(getpid())"
    let fm = FileManager.default
    try? fm.createDirectory(atPath: tmp + "/Alpha One/Inner", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: tmp + "/Alpha Two", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: tmp + "/Beta", withIntermediateDirectories: true)
    fm.createFile(atPath: tmp + "/Beta/file.srt", contents: Data())
    defer { try? fm.removeItem(atPath: tmp) }
    let t = (tmp as NSString).resolvingSymlinksInPath
    // A new window must be detected from the cheap window-server snapshot alone: this is what
    // lets the bar appear before any Accessibility tree walk finishes.
    let large = WindowServer.Window(id: 1, frame: CGRect(x: 0, y: 0, width: 500, height: 400))
    let small = WindowServer.Window(id: 2, frame: CGRect(x: 0, y: 0, width: 120, height: 100))
    let before = WindowServer.Snapshot(windows: [large])
    let after = WindowServer.Snapshot(windows: [large, small])
    check(after.ids == [1, 2], "snapshot ids")
    check(after.added(since: before) == [small], "snapshot added window")
    check(after.newest(since: before) == nil, "snapshot ignores small windows")
    let dialog = WindowServer.Window(id: 3, frame: CGRect(x: 0, y: 0, width: 480, height: 320))
    check(WindowServer.Snapshot(windows: [large, dialog]).newest(since: before) == dialog,
          "snapshot dialog candidate")
    let jitter = CGRect(x: 2, y: 1, width: 499, height: 400)
    check(WindowServer.matches(large.frame, jitter, tolerance: 8), "window frame match tolerates jitter")
    check(!WindowServer.matches(large.frame, small.frame, tolerance: 8), "window frame mismatch")
    check(WindowServer.Snapshot(windows: [dialog, large]).newest(since: before) == dialog,
          "snapshot picks the new dialog, not an existing window")
    check(WindowServer.Snapshot(windows: [large]).added(since: before).isEmpty, "snapshot no additions")
    check(Navigator.ancestorSteps(from: "/Volumes/Passport/A/B", to: "/Volumes/Passport") == 2,
          "go up on a volume path")

    let col1 = [URL(fileURLWithPath: t + "/Alpha One"), URL(fileURLWithPath: t + "/Beta")]
    let col2 = [URL(fileURLWithPath: t + "/Beta/file.srt")]
    check(Location.resolve(name: "Beta", urls: col1 + col2, document: nil, previous: nil, recents: []) == t + "/Beta", "column view")
    check(Location.resolve(name: (t as NSString).lastPathComponent, urls: col1, document: nil, previous: nil, recents: []) == t, "list view")
    check(Location.resolve(name: "Inner", urls: [], document: nil, previous: t + "/Alpha One", recents: []) == t + "/Alpha One/Inner", "empty child")
    check(Location.resolve(name: "Alpha One", urls: [], document: nil, previous: t + "/Alpha One/Inner", recents: []) == t + "/Alpha One", "went up")
    try? fm.createDirectory(atPath: t + "/Same/Same", withIntermediateDirectories: true)
    check(Location.resolve(name: "Same", urls: [], document: nil, previous: t + "/Same", recents: []) == t + "/Same", "stayed, not same-name child")
    check(Location.resolve(name: nil, urls: col2, document: nil, previous: nil, recents: []) == t + "/Beta", "no name")
    try? fm.createDirectory(atPath: t + "/Same/Same", withIntermediateDirectories: true)
    let nested = [URL(fileURLWithPath: t + "/Same/Same"), URL(fileURLWithPath: t + "/Alpha One")]
    check(Location.resolve(name: "Same", urls: [nested[0]], document: nil, previous: nil, recents: []) == t + "/Same", "same-name sub-folder")
    check(Location.resolve(name: "Beta", urls: [URL(fileURLWithPath: t + "/Beta"), nested[1]], document: nil, previous: nil, recents: []) == t + "/Beta", "empty folder in column view")
    check(Location.resolve(name: nil, urls: [], document: URL(fileURLWithPath: t + "/Beta"), previous: nil, recents: []) == t + "/Beta", "document folder wins without a name")
    check(Location.resolve(name: "Beta", urls: [], document: URL(fileURLWithPath: t + "/Alpha One"), previous: t + "/Beta", recents: []) == t + "/Beta", "previous match beats a wrong document")
    check(Location.resolve(name: "NoSuchFolderXYZ", urls: [], document: nil, previous: nil, recents: [t + "/Beta"]) == nil, "unknown name resolves to nothing")
    check(Location.resolve(name: "Alpha One", urls: [], document: nil, previous: nil, recents: [t + "/Alpha One"]) == t + "/Alpha One", "recent folder match")
    // Every named palette, in BOTH macOS appearances, must keep its text readable. This is what
    // prevents "yellow panel with white text" from ever shipping: a bad theme fails selftest.
    for theme in BarTheme.allCases {
        check(BarTheme(rawValue: theme.rawValue) == theme, "theme raw value \(theme.rawValue)")
        for appearance in [BarTheme.Appearance.light, .dark] {
            let name = "\(theme.rawValue)-\(appearance == .light ? "light" : "dark")"
            guard let p = theme.palette(for: appearance) else { continue }
            let panelL = ColorContrast.luminance(p.panel), fieldL = ColorContrast.luminance(p.field)
            // Strata's own rule: light surfaces >= 0.4 luminance, dark ones <= 0.12.
            check(appearance == .light ? (panelL >= 0.4 && fieldL >= 0.4)
                                       : (panelL <= 0.12 && fieldL <= 0.12), "\(name) surface level")
            check(ColorContrast.ratio(p.panel, p.pathText) >= 4.5, "\(name) path contrast")
            check(ColorContrast.ratio(p.field, p.fieldText) >= 4.5, "\(name) filename contrast")
            check(ColorContrast.ratio(p.field, p.placeholder) >= 3.0, "\(name) placeholder contrast")
            check(ColorContrast.ratio(p.selection, p.selectedText) >= 4.5, "\(name) selection contrast")
            check(ColorContrast.ratio(p.panel, p.caret) >= 4.5, "\(name) accent contrast")
        }
    }

    print(ok ? "selftest ok" : "selftest FAILED")
    return ok
}
