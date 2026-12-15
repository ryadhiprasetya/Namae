import AppKit
import ApplicationServices
import ServiceManagement

// Namae: a floating filename editor for macOS Save dialogs.

setvbuf(stdout, nil, _IOLBF, 0)

let logURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/Namae.log")

/// Keep the support log bounded. Only rotated after many writes, so the check is not on the hot
/// path of every message.
private let logCountLock = NSLock()
private var logWriteCount = 0
private let logSizeLimit = 1_000_000

private func rotateLogIfNeeded() {
    guard let size = try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? NSNumber,
          size.intValue > logSizeLimit else { return }
    if ProcessInfo.processInfo.environment["NAMAE_LAUNCHD"] != nil {
        // launchd holds stdout/stderr open on this file: renaming it away would leave the
        // descriptors writing to the unlinked old inode forever. Truncate in place instead
        // and rewind the descriptors so the next lines start at offset 0.
        if let h = try? FileHandle(forWritingTo: logURL) {
            try? h.truncate(atOffset: 0)
            try? h.close()
        }
        lseek(STDOUT_FILENO, 0, SEEK_SET)
        lseek(STDERR_FILENO, 0, SEEK_SET)
        return
    }
    let old = logURL.deletingPathExtension().appendingPathExtension("old.log")
    try? FileManager.default.removeItem(at: old)
    try? FileManager.default.moveItem(at: logURL, to: old)
}

func log(_ message: String) {
    let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
    let line = "\(stamp) \(message)\n"
    print(line, terminator: "")
    guard isatty(STDOUT_FILENO) == 0 else { return }
    // Hold the lock across rotate + append: releasing it in between let concurrent writers
    // interleave seek/write pairs and resurrect the just-rotated file.
    logCountLock.lock()
    defer { logCountLock.unlock() }
    logWriteCount += 1
    if logWriteCount % 128 == 0 { rotateLogIfNeeded() }
    // Under launchd, stdout already is the log file; otherwise append ourselves.
    guard ProcessInfo.processInfo.environment["NAMAE_LAUNCHD"] == nil else { return }
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.data(using: .utf8)!.write(to: logURL)
    }
}

/// Decisions shared by the filename writer and its self-tests.
enum FilenameEdit {
    /// When the dialog replaces our name with a different base (e.g. the Format popup rewrites
    /// the field from the app's stale model), restore the authored base but keep the extension
    /// the dialog just chose. A change of extension alone is the dialog's normalisation, so it
    /// is deliberately left alone.
    static func restoringName(authored: String, after value: String) -> String? {
        guard value != authored,
              (value as NSString).deletingPathExtension != (authored as NSString).deletingPathExtension else { return nil }
        let ext = (value as NSString).pathExtension
        let base = (authored as NSString).deletingPathExtension
        return ext.isEmpty ? authored : ((base as NSString).appendingPathExtension(ext) ?? authored)
    }
}

/// Manual update checking against GitHub Releases. No automatic polling and no updater
/// framework: the user asks, Namae compares versions, then offers the DMG download.
enum UpdateVersion {
    static func normalized(_ version: String) -> String {
        var v = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v
    }

    /// Numeric dotted comparison, so 1.10 > 1.9 and 1.1 == 1.1.0.
    static func isNewer(_ latest: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            normalized(s).split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(latest), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

struct GitHubRelease: Decodable {
    let tagName: String?
    let htmlURL: String?
    let assets: [Asset]?

    struct Asset: Decodable {
        let name: String?
        let browserDownloadURL: String?
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case assets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decodeIfPresent(String.self, forKey: .tagName)
        htmlURL = try c.decodeIfPresent(String.self, forKey: .htmlURL)
        if let raw = try c.decodeIfPresent([GitHubAssetRaw].self, forKey: .assets) {
            assets = raw.map { Asset(name: $0.name, browserDownloadURL: $0.browserDownloadURL) }
        } else {
            assets = nil
        }
    }

    private struct GitHubAssetRaw: Decodable {
        let name: String?
        let browserDownloadURL: String?
        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    /// Prefer the DMG asset; fall back to the release page so the user can always download.
    var downloadURLString: String? {
        assets?.first { ($0.name?.lowercased().hasSuffix(".dmg") ?? false) }?.browserDownloadURL ?? htmlURL
    }
}

final class Controller: NSObject, BarDelegate {
    private let bar = Bar()
    private lazy var statusMenu = StatusMenu { [weak self] in self?.menuEntries() ?? [] }
    private var panel: FilePanel?
    private var finding = false
    private var scanning = false
    /// Bumped whenever a panel is adopted or dropped, so a scan finishing late can tell its
    /// result belongs to a previous dialog and must not touch the current one's state.
    private var scanGeneration = 0
    private var lastButtonCache = Date.distantPast
    private var navigating = false
    private var checkPending = false
    private var lastScan = Date.distantPast
    private var lastPoll = Date.distantPast
    private var lastMatch = Date.distantPast
    private var lastAXFrame = Date.distantPast
    private var lastWindowCheck = Date.distantPast
    private let defaults = UserDefaults.standard
    private var trusted = false
    /// Test hook: treat this process as the front app (set with the "pid:<n>" command).
    private var forcedPid: pid_t?
    /// Last look at the front app's windows (window server); the app is only asked when this changes.
    private var lastSnapshot: WindowServer.Snapshot?
    private var findRetries = 0
    private var lastFind = Date.distantPast
    private var lastTrustCheck = Date.distantPast
    /// Looks at the window list 4×/s for a moment after a click or app switch (when dialogs appear),
    /// and once a second otherwise.
    private var busyUntil = Date.distantPast
    private var lastLook = Date.distantPast
    private var lastFilenamePoll = Date.distantPast
    private var filenameReadPending = false
    private var filenameWriteGeneration = 0
    private var filenameWriteWork: DispatchWorkItem?
    private var pendingFilenameWrite: String?
    /// The last name the user typed in Namae. The app may rewrite the native field from its own
    /// stale model when the Format popup changes; this is what we put back.
    private var authoredFilename: String?
    private var lastFilenameRestore = Date.distantPast
    /// Set when the dialog's Format popup changes; only then may we restore an overwritten name.
    private var formatChangePending = false
    private var formatChangeAt = Date.distantPast
    /// Take over the keyboard once the dialog's filename has been read.
    private var focusPending = false
    private var lastKnownPath: String?
    /// The tracked Save dialog: closed, renamed, or folder pop-up changed.
    private var panelWatcher: AXWatcher?
    /// Runs once per screen refresh, only while the bar is on screen.
    private lazy var clock = FrameClock { [weak self] in self?.frameTick() }
    private var clickRescan: DispatchWorkItem?
    /// After a click on a dialog's Save/Cancel the dialog is closing: keep the bar hidden meanwhile.
    private var hiddenUntil = Date.distantPast
    private var globalMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    /// Short-lived 0.12 s poll while something just happened (click, app switch, new window).
    private var busyTimer: Timer?
    /// App-level AX notifications: a Save sheet/window announces itself instead of waiting for the 0.5 s poll.
    private var appWatcher: AXWatcher?
    private var appWatchPid: pid_t?
    private var findStarted = Date.distantPast
    private var barShownLogged = false
    /// An AX notification says a dialog appeared even if the window-server list looks unchanged.
    private var forceFind = false
    private var updateCheckInFlight = false
    /// Text typed in Namae whose flush to the dialog is deferred until a click into the
    /// dialog settles: if the click selected a file, the flush is skipped so the old
    /// Namae text cannot overwrite the file the user just picked.
    private var clickFlushText: String?
    private var clickFlushNativeValue: String?

    private func frontPid() -> pid_t? {
        forcedPid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private var enabled: Bool {
        get { defaults.object(forKey: Prefs.enabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Prefs.enabled) }
    }
    /// Installed by install.sh: its LaunchAgent starts Namae at login, so the app doesn't register itself.
    private var startedByInstallScript: Bool { ProcessInfo.processInfo.environment["NAMAE_LAUNCHD"] != nil }

    func start() {
        guard runningFromApplications() else { return }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Float(Timing.systemAXTimeout))
        bar.delegate = self
        statusMenu.start()
        registerLoginItemOnce()
        trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        statusMenu.updateIcon()      // the icon was drawn before the permission was known
        log("started (pid \(getpid())), accessibility \(trusted ? "granted" : "NOT granted yet")")
        if let pid = frontPid() { watchApp(pid) }

        // Watches window changes through the window server (free for other apps).
        // Clicks and app switches also call check() immediately via scheduleCheck().
        let slow = Timer(timeInterval: Timing.idlePoll, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(slow, forMode: .common)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Clicks in the Save dialog can change its current folder.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] e in
            self?.globalMouse(e)
        }
        // Esc pressed while the dialog itself has the keyboard closes it without any click.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard e.keyCode == Keys.escape, let self, let p = panel, frontPid() == p.pid else { return }
            self.hideForClosingDialog()
            self.scheduleCheck()
        }

        // Test hooks, off unless turned on with: defaults write local.namae.helper debug -bool true
        // (any program can send these, so they stay off in normal use).
        if defaults.bool(forKey: Prefs.debug) {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(debugCommand(_:)), name: Notification.Name("local.namae.cmd"),
                object: nil, suspensionBehavior: .deliverImmediately)
            log("debug commands on")
        }
    }

    // MARK: Watching for Save dialogs

    @objc private func appActivated(_ note: Notification) {
        // Hide right away when you switch apps; don't wait for the next look.
        if let p = panel {
            if frontPid() != p.pid {
                bar.hide()
                clock.stop()
            } else {
                clock.start()
            }
        }
        lastSnapshot = nil      // a different app: look at its windows afresh
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            watchApp(app.processIdentifier)
        }
        scheduleCheck()
    }

    /// Watches the front app's own Accessibility notifications. A Save sheet (Illustrator uses one)
    /// posts AXSheetCreated / AXFocusedWindowChanged the moment it opens, so Namae can look right
    /// away instead of waiting for the next 0.5 s window-server poll.
    private func watchApp(_ pid: pid_t) {
        guard pid != getpid(), appWatchPid != pid else { return }
        appWatcher?.stop()      // drops the previous app's notifications before replacing it
        appWatcher = nil
        guard let watcher = AXWatcher(pid: pid) else { return }
        appWatchPid = pid
        watcher.handler = { [weak self] name, _ in
            // Delivered on the main run loop; scheduleCheck coalesces a burst of notifications.
            // No search is needed while a dialog is already tracked.
            guard let self, self.panel == nil else { return }
            // A focus change alone must not launch two full AX tree walks.
            if name == kAXSheetCreatedNotification || name == kAXWindowCreatedNotification {
                self.forceFind = true
            }
            self.scheduleCheck()
        }
        appWatcher = watcher
        // Registration touches the watcher's observer and run-loop source: it must run on the
        // same thread as stop(), or an app switch can free the observer mid-registration.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.appWatchPid == pid, self.appWatcher === watcher else { return }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, Float(Timing.watcherAXTimeout))
            watcher.watch(app, [kAXSheetCreatedNotification, kAXWindowCreatedNotification,
                                kAXFocusedWindowChangedNotification])
        }
    }

    /// Runs `check()` once soon, however many triggers arrive together.
    private func scheduleCheck() {
        busyUntil = Date().addingTimeInterval(Timing.busyWindow)
        startBusyPolling()
        guard !checkPending else { return }
        checkPending = true
        DispatchQueue.main.async { self.checkPending = false; self.check() }
    }

    /// While something just happened, look at the window list several times a second. The
    /// window-server snapshot is cheap; the expensive Accessibility search stays on its dedicated
    /// queue and is rate-limited by `Timing.findGap`.
    private func startBusyPolling() {
        guard busyTimer == nil, Date() < busyUntil else { return }
        let timer = Timer(timeInterval: Timing.busyPoll, repeats: true) { [weak self] _ in self?.busyTick() }
        RunLoop.main.add(timer, forMode: .common)
        busyTimer = timer
    }

    private func stopBusyPolling() {
        busyTimer?.invalidate()
        busyTimer = nil
    }

    private func busyTick() {
        if Date() >= busyUntil { stopBusyPolling(); return }
        check()
    }

    /// Looks at the front app's windows and asks Accessibility whether a new window is a Save dialog.
    private func check() {
        if Date().timeIntervalSince(lastTrustCheck) > 3 {
            lastTrustCheck = Date()
            let nowTrusted = AXIsProcessTrusted()
            if nowTrusted != trusted {
                trusted = nowTrusted
                log("accessibility \(trusted ? "granted" : "revoked")")
                statusMenu.updateIcon()
                if trusted, let pid = frontPid() {
                    watchApp(pid)
                    lastSnapshot = nil
                    findRetries = max(findRetries, 3)
                }
            }
        }
        guard enabled, trusted, let pid = frontPid() else { dropPanel(); return }
        if pid == getpid() {
            // Our own update-check alert (or any modal) makes Namae frontmost briefly; dropping
            // the panel then would wipe the session of a dialog still open behind the modal.
            if NSApp.modalWindow == nil { dropPanel() }
            return
        }
        if Date() < busyUntil { startBusyPolling() }
        let now = Date()
        if now >= busyUntil && findRetries == 0 && now.timeIntervalSince(lastLook) < 1 { return }   // quiet: once a second
        lastLook = now
        let snap = WindowServer.snapshot(pid: pid)
        let previous = lastSnapshot
        // The new window's frame comes from the same cheap call: the bar can be placed before
        // any Accessibility tree walk returns. No hint right after an app switch (every window
        // looks "new" then), so we never dock the bar at the app's main window by mistake.
        let candidate = previous.flatMap { snap.newest(since: $0) }

        if let p = panel {
            var keep: Bool
            if p.pid != pid {
                keep = false
            } else if navigating {
                keep = true
            } else if let id = p.windowID {
                keep = snap.ids.contains(id)
            } else {
                // No window id yet; keep it and let frameTick verify via AX.frame off the hot path.
                // Calling AX.isAlive here could block the main thread for the messaging timeout.
                keep = true
            }
            if keep {
                lastSnapshot = snap
                if !clock.running { clock.start() }
                // Changes arrive as notifications, plus a rare safety re-read.
                if !scanning && !navigating && Date().timeIntervalSince(lastScan) > Timing.locationRescan { scanLocation() }
                return
            }
            dropPanel()
            lastSnapshot = nil
        }

        if forceFind {
            forceFind = false
            findRetries = max(findRetries, 2)   // a sheet may open without a new window-server id
        }
        let idsChanged = previous.map { snap.ids != $0.ids } ?? !snap.windows.isEmpty
        if idsChanged {
            lastSnapshot = snap
            findRetries = 3          // a dialog may still be animating in: allow a couple more tries
            // Opening a dialog with a keyboard shortcut need not produce a click or an AX
            // notification. Give detection a short burst instead of waiting 0.5 s for idle poll.
            busyUntil = max(busyUntil, Date().addingTimeInterval(Timing.windowBurst))
            startBusyPolling()
        }
        let gap = candidate == nil ? Timing.findGap : Timing.findGap / 2
        guard findRetries > 0, !finding, now.timeIntervalSince(lastFind) > gap else { return }
        findRetries -= 1
        lastFind = Date()
        finding = true
        findStarted = Date()
        let frameHint = candidate?.frame
        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
        NamaeQueue.find.async {
            let search = Stopwatch()
            let found = SaveDialogFinder.find(pid: pid)
            let seconds = search.elapsed
            let requests = search.requests
            DispatchQueue.main.async {
                self.finding = false
                log("dialog search in \(appName): \(seconds) s, \(requests) AX requests")
                guard let found, self.panel == nil, self.frontPid() == found.pid else { return }
                self.findRetries = 0
                self.adopt(found, appName: appName, frameHint: frameHint)
            }
        }
    }

    private func adopt(_ p: FilePanel, appName: String, frameHint: CGRect?) {
        AXUIElementSetMessagingTimeout(p.element, Float(Timing.dialogAXTimeout))
        panel = p
        p.filenameField = nil
        p.filename = nil
        p.filenameEditable = false
        lastFilenamePoll = .distantPast
        lastFilenameRestore = .distantPast
        lastMatch = .distantPast
        authoredFilename = nil
        formatChangePending = false
        formatChangeAt = .distantPast
        scanGeneration += 1     // invalidate any scan still running for the previous dialog
        scanning = false
        hiddenUntil = .distantPast   // a new dialog must not inherit the previous close delay

        // The window-server snapshot already carries the frame. Placing from it keeps the main
        // thread free of Accessibility calls, so the bar shows in the same run loop as detection.
        if let f = frameHint, f.width > 150, f.height > 80 {
            p.frame = f
            p.windowID = WindowServer.windowID(pid: p.pid, frame: f)
        }
        // With no window-server hint (e.g. a sheet announced only by AX), frameTick reads the
        // frame off the main thread and shows the bar as soon as that result arrives.
        log("Save dialog found: \(appName) (pid \(p.pid)) id=\(p.identifier ?? "-") window=\(p.windowID.map(String.init) ?? "unmatched")")

        bar.setFilename(nil, editable: false, visible: true, force: true)
        // Show the app's last known folder immediately, replacing the previous dialog's trail in
        // one render while the first Accessibility scan is still running.
        let bid = NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier
        let hint = bid.flatMap { (defaults.dictionary(forKey: Prefs.lastByApp) as? [String: String])?[$0] }
            .flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? lastKnownPath
        bar.setPathBar(hint, reset: true)

        focusPending = true
        let watcher = AXWatcher(pid: p.pid)
        watcher?.handler = { [weak self] name, element in self?.panelEvent(name, element) }
        watcher?.watch(p.element, [kAXUIElementDestroyedNotification, kAXTitleChangedNotification])
        panelWatcher = watcher

        if p.windowID == nil { matchWindow(p) }   // asynchronous; frameTick keeps retrying
        cacheDialogButtons(p)
        frameTick()
        clock.start()
        // The filename is what the user sees first; resolve it before the heavier folder scan.
        scanFilename()
        scanLocation()
    }

    /// Reads the Save/Cancel frames once so a click on them can hide the bar on mouse-down —
    /// the dialog may vanish before a hit test would even reach the main thread.
    private func cacheDialogButtons(_ p: FilePanel) {
        NamaeQueue.find.async { [weak self] in
            let attrs = AX.multi(p.element, [kAXDefaultButtonAttribute, kAXCancelButtonAttribute])
            var frames = [CGRect]()
            for name in [kAXDefaultButtonAttribute, kAXCancelButtonAttribute] {
                guard let v = attrs[name], CFGetTypeID(v) == AXUIElementGetTypeID(),
                      let f = AX.frame(v as! AXUIElement) else { continue }
                frames.append(f)
            }
            if frames.isEmpty {
                // Sheets that don't expose the button attributes: find them by title instead.
                for titles in [SaveDialogFinder.saveButtons, ["Cancel"]] {
                    guard let self, let b = self.findButton(in: p.element, titles: titles),
                          let f = AX.frame(b) else { continue }
                    frames.append(f)
                }
            }
            DispatchQueue.main.async {
                guard self?.panel === p else { return }
                p.buttonFrames = frames
            }
        }
    }

    /// Finds the window-server id for the tracked window (so it can be followed without asking the app).
    private func matchWindow(_ p: FilePanel) {
        guard panel === p, p.windowID == nil else { return }
        NamaeQueue.find.async {
            guard let f = AX.frame(p.element) else { return }
            let id = WindowServer.windowID(pid: p.pid, frame: f)
            DispatchQueue.main.async {
                guard self.panel === p, p.windowID == nil else { return }
                p.frame = f
                if let id {
                    p.windowID = id
                    log("window matched: \(id)")
                }
            }
        }
    }

    private func panelEvent(_ name: String, _ element: AXUIElement) {
        guard let p = panel else { return }
        switch name {
        case kAXUIElementDestroyedNotification:
            if CFEqual(element, p.element) {
                if bar.visible { log("window closed: bar hidden") }
                bar.hide()          // closed: hide this instant
                dropPanel()
                scheduleCheck()
            } else if let field = p.filenameField, CFEqual(element, field) {
                panelWatcher?.unwatch(field)
                p.filenameField = nil
                p.filename = nil
                p.filenameEditable = false
                bar.setFilename(nil, editable: false, visible: true, force: true)
                scanFilename()
            }
        case kAXTitleChangedNotification:
            scanFilename()
            if !navigating { scanLocation() }
        case kAXValueChangedNotification:
            if let field = p.filenameField, CFEqual(element, field) {
                refreshFilenameValue(p, field: field)
            } else if let pop = p.popup, CFEqual(element, pop) {
                if !navigating { scanLocation() }
            } else {
                // A different popup (File Format) can make the app rewrite the name field from
                // its own stale model. Remember that, then re-read the field after the app settles.
                formatChangePending = true
                formatChangeAt = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, self.panel === p, let field = p.filenameField else { return }
                    self.refreshFilenameValue(p, field: field)
                }
            }
        default:
            break
        }
    }

    /// Keeps the bar glued to its window. Runs every screen refresh, only while the bar is shown.
    private func frameTick() {
        guard let p = panel else { clock.stop(); return }
        guard frontPid() == p.pid, Date() >= hiddenUntil else { bar.hide(); return }
        if p.windowID == nil, Date().timeIntervalSince(lastMatch) > Timing.windowMatchRetry {
            lastMatch = Date()
            matchWindow(p)
        }
        var frame: CGRect?
        if let id = p.windowID {
            frame = WindowServer.frame(of: id)
        } else {
            frame = p.frame
            // No window id: the cheap window-server list still tells us the instant the dialog
            // disappears, instead of waiting for an AX destruction notification from a busy app.
            if let cached = p.frame, Date().timeIntervalSince(lastWindowCheck) > 0.1 {
                lastWindowCheck = Date()
                if !WindowServer.hasWindow(pid: p.pid, near: cached) { frame = nil }
            }
            // A busy app can hold an AX call for the messaging timeout: never read its frame on
            // the main thread. The background result is applied below and immediately placed.
            if frame != nil, Date().timeIntervalSince(lastAXFrame) > Timing.frameFallbackPoll {
                lastAXFrame = Date()
                NamaeQueue.find.async {
                    guard let f = AX.frame(p.element),
                          WindowServer.hasWindow(pid: p.pid, near: f) else { return }
                    DispatchQueue.main.async {
                        guard self.panel === p, p.windowID == nil,
                              self.frontPid() == p.pid, Date() >= self.hiddenUntil else { return }
                        p.frame = f
                        self.bar.place(near: f)
                        self.bar.show()
                    }
                }
            }
        }
        guard let f = frame, f.width > 150, f.height > 80 else {
            // Closed, minimised or moved to another Space: hide now, check() tidies up.
            if bar.visible { log("window left the screen: bar hidden") }
            bar.hide()
            return
        }
        if let old = p.frame, old != f {
            clock.boost(0.4)   // it moved: follow every frame for a moment
            // Cached Save/Cancel frames are only valid at the old position: refresh them
            // (throttled, since a drag changes the frame every tick).
            if !p.buttonFrames.isEmpty, Date().timeIntervalSince(lastButtonCache) > 1 {
                lastButtonCache = Date()
                p.buttonFrames = []
                cacheDialogButtons(p)
            }
        }
        p.frame = f
        bar.place(near: f)
        bar.show()
        if !barShownLogged {
            barShownLogged = true
            log("Namae bar shown \(String(format: "%.2f", Date().timeIntervalSince(findStarted))) s after the search started")
        }
        if let field = p.filenameField, !bar.isFilenameEditing,
           Date().timeIntervalSince(lastFilenamePoll) >= Timing.filenamePoll {
            lastFilenamePoll = Date()
            refreshFilenameValue(p, field: field)
        }
        // Fallback for dialogs that don't announce folder changes. The AX read must NOT run on
        // the main thread: a busy app can hold it for the messaging timeout and stutter the bar.
        if !scanning, !navigating, Date().timeIntervalSince(lastPoll) > Timing.fallbackLocationPoll, let pop = p.popup {
            lastPoll = Date()
            NamaeQueue.scan.async {
                let value = AX.string(pop, kAXValueAttribute)
                DispatchQueue.main.async {
                    guard self.panel === p, !self.scanning, !self.navigating,
                          let value, value != p.popupValue else { return }
                    self.scanLocation()
                }
            }
        }
    }

    private func globalMouse(_ e: NSEvent) {
        busyUntil = Date().addingTimeInterval(Timing.busyWindow)   // a click may open a dialog: look closely for a moment
        startBusyPolling()
        guard let p = panel, let top = NSScreen.screens.first?.frame.maxY else { return }
        let m = NSEvent.mouseLocation
        let point = CGPoint(x: m.x, y: top - m.y)      // Accessibility coordinates
        if e.type == .leftMouseDown {
            clock.boost(0.3)        // maybe starting to drag the window: follow every frame while held
            if bar.visible {
                if frontPid() == p.pid, !bar.panel.frame.contains(m) {
                    focusPending = false   // user chose the dialog over our pending first-focus
                    if p.buttonFrames.contains(where: { $0.contains(point) }) {
                        // Save/Cancel: the panel reads the field on mouse-up, so flush NOW.
                        if let pending = clickFlushText {
                            clickFlushText = nil
                            clickFlushNativeValue = nil
                            writeFilename(pending, immediate: true)
                        } else {
                            bar.finishFilenameEditing()
                        }
                    } else if let typed = bar.captureFilenameEditingText() {
                        // Clicking a file/sidebar/native field will likely change the name
                        // on mouse-up. Resign without writing, and decide after it settles:
                        // flushing unconditionally raced the selection and overwrote the
                        // clicked file's name with our stale text (first click "did nothing").
                        clickFlushText = typed
                        clickFlushNativeValue = p.filename
                        p.filename = typed
                        authoredFilename = typed
                        bar.endFilenameEditing()
                    } else if clickFlushText == nil {
                        bar.endFilenameEditing()
                    }
                }
                // Cached button frames make a Save/Cancel click hide the bar on mouse-down,
                // in the same run loop as the click. The hit test below is only a fallback for
                // dialogs whose buttons were not readable when the bar appeared.
                if p.buttonFrames.contains(where: { $0.contains(point) }) {
                    hideForClosingDialog()
                } else {
                    hideIfClosingClick(p, at: point)
                }
            }
            return
        }
        // A click may have opened another folder; look again once it has settled
        // (some macOS versions don't announce the change).
        if e.type == .leftMouseUp, frontPid() == p.pid {
            clickRescan?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.panel === p else { return }
                self.decideClickFlush(p)
                guard !self.navigating else { return }
                self.scanLocation()
            }
            clickRescan = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    /// After a click into the dialog settles: flush the deferred Namae text only if the
    /// native field still holds its pre-click value. If the click selected a file (or
    /// folder), the native value changed — adopt it instead of overwriting it.
    private func decideClickFlush(_ p: FilePanel) {
        guard let text = clickFlushText else { return }
        let expectedNative = clickFlushNativeValue
        clickFlushText = nil
        clickFlushNativeValue = nil
        guard let field = p.filenameField else { return }
        NamaeQueue.filename.async { [weak self] in
            let value = AX.string(field, kAXValueAttribute)
            DispatchQueue.main.async {
                guard let self, self.panel === p else { return }
                if value == expectedNative {
                    self.writeFilename(text, immediate: true)
                } else if let value, value != text {
                    p.filename = value
                    self.bar.setFilename(value, editable: p.filenameEditable, visible: true, force: true)
                    self.takeFocusIfPending()
                }
            }
        }
    }

    /// Hides the dialog bar at once when you click the dialog's Save/Cancel (the dialog is closing).
    private func hideIfClosingClick(_ p: FilePanel, at point: CGPoint) {
        let element = p.element
        NamaeQueue.hitTest.async {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
                  let hit else { return }
            let buttons = [kAXDefaultButtonAttribute, kAXCancelButtonAttribute].compactMap { AX.element(element, $0) }
            let parent = AX.element(hit, kAXParentAttribute)
            let isButton = { (button: AXUIElement) -> Bool in
                CFEqual(button, hit) || (parent.map { CFEqual(button, $0) } ?? false)
            }
            guard buttons.contains(where: isButton) else { return }
            DispatchQueue.main.async {
                // A slow hit test must not hide a newer dialog adopted while it was in flight.
                guard self.panel === p else { return }
                self.hiddenUntil = Date().addingTimeInterval(0.6)
                self.bar.hide()
            }
        }
    }

    private func dropPanel() {
        guard let p = panel else { return }
        if let path = p.path {
            if let bid = NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier {
                var map = defaults.dictionary(forKey: Prefs.lastByApp) as? [String: String] ?? [:]
                map[bid] = path
                defaults.set(map, forKey: Prefs.lastByApp)
            }
        }
        log("Save dialog gone (last folder: \(p.path ?? "unknown"))")
        filenameWriteWork?.cancel()
        filenameWriteWork = nil
        pendingFilenameWrite = nil
        authoredFilename = nil
        formatChangePending = false
        scanGeneration += 1     // a late scan finish must not clear the next dialog's scan
        scanning = false
        navigating = false
        clickRescan?.cancel()
        clickRescan = nil
        focusPending = false
        barShownLogged = false
        panel = nil
        panelWatcher = nil
        clock.stop()
        bar.setFilename(nil, editable: false, visible: false, force: true)
        bar.clearPathRow()
        bar.hide()
    }

    private func takeFocusIfPending() {
        guard focusPending else { return }
        focusPending = false
        bar.focusFilename()
    }

    /// Changing the Format popup makes the app rewrite the native name field from its own,
    /// stale model — undoing a rename made in Namae. Put the authored name back in the field
    /// and keep it in the bar; the final write commits it through the app's edit pipeline.
    private func restoreAuthoredFilename(_ value: String, in p: FilePanel, field: AXUIElement) -> Bool {
        // Never fight edits the user makes in the dialog's own field. Only a Format popup
        // change, which is known to rewrite the field from the app's stale model, may restore.
        guard formatChangePending, Date().timeIntervalSince(formatChangeAt) < 3,
              let authored = authoredFilename,
              let restored = FilenameEdit.restoringName(authored: authored, after: value),
              Date().timeIntervalSince(lastFilenameRestore) > 0.4 else { return false }
        formatChangePending = false
        lastFilenameRestore = Date()
        authoredFilename = restored
        // A pending debounced write would otherwise overwrite the restored name with the old one.
        filenameWriteWork?.cancel()
        filenameWriteWork = nil
        filenameWriteGeneration += 1
        pendingFilenameWrite = nil
        p.filename = restored
        NamaeQueue.filename.async {
            let set = AX.set(field, kAXValueAttribute, restored as CFString)
            let current = AX.string(field, kAXValueAttribute)
            DispatchQueue.main.async {
                guard self.panel === p, let f = p.filenameField, CFEqual(f, field) else { return }
                p.filename = set ? restored : (current ?? value)
                self.bar.setFilename(p.filename!, editable: p.filenameEditable, visible: true, force: true)
                log(set ? "restored filename after dialog rewrote it" : "could not restore filename after dialog rewrote it")
            }
        }
        return true
    }

    /// Discovers the Save dialog's filename control off the main thread and watches it for
    /// value changes and replacement. A nil result leaves the filename section blank.
    private func refreshFilenameValue(_ p: FilePanel, field: AXUIElement) {
        guard panel === p, !filenameReadPending else { return }
        filenameReadPending = true
        NamaeQueue.filename.async {
            let value = AX.string(field, kAXValueAttribute)
            DispatchQueue.main.async {
                self.filenameReadPending = false
                guard self.panel === p, let current = p.filenameField,
                      CFEqual(current, field), let value else { return }
                // The user already has the keyboard in Namae's field: never steal it back
                // later for a pending first-focus that this poll can no longer deliver.
                if self.bar.isFilenameEditing { self.focusPending = false }
                guard value != p.filename else { return }
                // While Namae owns the keyboard, or a write is queued/in flight, the AX value
                // is stale or mid-normalisation. Applying it here is what corrupted typing.
                guard !self.bar.isFilenameEditing, self.pendingFilenameWrite == nil,
                      self.clickFlushText == nil else { return }
                if self.restoreAuthoredFilename(value, in: p, field: field) { return }
                if self.formatChangePending, Date().timeIntervalSince(self.formatChangeAt) > 3 {
                    self.formatChangePending = false
                }
                self.filenameWriteGeneration += 1
                p.filename = value
                self.bar.setFilename(value, editable: p.filenameEditable, visible: true, force: true)
                self.takeFocusIfPending()
            }
        }
    }

    private func scanFilename() {
        guard let p = panel else { return }
        let dialog = p.element
        let previousField = p.filenameField
        let generation = filenameWriteGeneration
        NamaeQueue.scan.async {
            let found = SaveDialogFinder.filenameField(in: dialog)
            let liveFound = found.flatMap { AX.isAlive($0.element) ? $0 : nil }
            let editable = liveFound.map { AX.isSettable($0.element, kAXValueAttribute) } ?? false
            let previousValue: String?
            if liveFound == nil, let previousField, AX.isAlive(previousField) {
                previousValue = AX.string(previousField, kAXValueAttribute)
            } else {
                previousValue = nil
            }
            DispatchQueue.main.async {
                guard self.panel === p else { return }
                if self.bar.isFilenameEditing { self.focusPending = false }
                // A write started after this walk began owns the value now; applying the
                // walk's snapshot would undo it (its completion would then fail its guard).
                guard self.filenameWriteGeneration == generation || self.pendingFilenameWrite == nil else { return }
                guard let found = liveFound else {
                    if let value = previousValue {
                        if let old = p.filenameField, self.restoreAuthoredFilename(value, in: p, field: old) { return }
                        p.filename = value
                        self.bar.setFilename(value, editable: p.filenameEditable, visible: true, force: true)
                        self.takeFocusIfPending()
                        return
                    }
                    p.filenameField = nil
                    p.filename = nil
                    p.filenameEditable = false
                    self.focusPending = false
                    self.bar.setFilename(nil, editable: false, visible: true, force: true)
                    return
                }
                if let old = p.filenameField, CFEqual(old, found.element), p.filename == found.value {
                    // Same field, same text — but a previously latched read-only/editable
                    // state may be stale (e.g. after a transient AX failure). Reapply it.
                    if p.filenameEditable != editable {
                        p.filenameEditable = editable
                        self.bar.setFilename(p.filename, editable: editable, visible: true, force: true)
                    }
                    return
                }
                if self.bar.isFilenameEditing, let old = p.filenameField, CFEqual(old, found.element) { return }
                if self.restoreAuthoredFilename(found.value, in: p, field: found.element) { return }
                p.filenameField = found.element
                p.filename = found.value
                p.filenameEditable = editable
                self.panelWatcher?.watch(found.element, [kAXValueChangedNotification, kAXUIElementDestroyedNotification])
                self.bar.setFilename(found.value, editable: p.filenameEditable, visible: true, force: true)
                self.takeFocusIfPending()
                log("filename field found (\(found.value.count) characters)")
                if !p.filenameEditable { log("filename field is read-only through Accessibility") }
            }
        }
    }

    /// AX writes land in the field editor but never post `controlTextDidChange`, so NSSavePanel
    /// keeps its own filename/file-format state and can restore the original name on save —
    /// most visibly when .pdf becomes .ai. A net-zero keystroke in the dialog's own field editor
    /// makes AppKit re-read the whole string, which is what native typing does.
    /// Only final writes use this: live typing keeps the keyboard in Namae.
    private func commitFilenameEdit(in p: FilePanel, field: AXUIElement, text: String) -> Bool {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != p.pid {
            _ = AX.set(p.app, kAXFrontmostAttribute, kCFBooleanTrue as CFTypeRef)
            for _ in 0..<15 where NSWorkspace.shared.frontmostApplication?.processIdentifier != p.pid {
                usleep(20_000)
            }
        }
        // The focused element may be the field's editor sub-element rather than the field
        // itself (Illustrator sheets report it that way), so accept the field or anything
        // inside it — walking the focused element's ancestors covers both shapes.
        func isInField(_ element: AXUIElement?) -> Bool {
            var node = element
            for _ in 0..<10 {
                guard let current = node else { return false }
                if CFEqual(current, field) { return true }
                node = AX.element(current, kAXParentAttribute)
            }
            return false
        }
        var focused = AX.element(p.app, kAXFocusedUIElementAttribute)
        if !isInField(focused) {
            _ = AX.set(field, kAXFocusedAttribute, kCFBooleanTrue as CFTypeRef)
            focused = AX.element(p.app, kAXFocusedUIElementAttribute)
        }
        if !isInField(focused), let f = AX.frame(field) {
            Keys.click(at: CGPoint(x: f.midX, y: f.midY))   // some dialogs only focus on a click
            focused = AX.element(p.app, kAXFocusedUIElementAttribute)
        }
        // Never send keys when we cannot prove the name field owns them: space would otherwise
        // activate a focused Save/Cancel button.
        guard isInField(focused) else {
            log("filename commit skipped: dialog name field is not focused")
            return false
        }
        // No selection: the throw-away key must not replace what the user typed.
        var cfRange = CFRange(location: (text as NSString).length, length: 0)
        if let range = AXValueCreate(.cfRange, &cfRange) {
            _ = AX.set(field, kAXSelectedTextRangeAttribute, range)
        }
        usleep(40_000)
        // Re-check frontmost before EVERY keystroke and address the dialog's pid directly:
        // a Cmd-Tab in the gaps must abort the commit, never deliver Space/Delete elsewhere.
        for key in [Keys.right, Keys.space, Keys.delete] {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == p.pid else {
                log("filename commit aborted: dialog app lost frontmost during keystrokes")
                return false
            }
            Keys.post(key, to: p.pid)    // Right first: collapses any base-name selection to the end
        }
        usleep(60_000)
        log("filename committed through the dialog's field editor")
        return true
    }

    private func writeFilename(_ text: String, immediate: Bool, commit: Bool = false,
                               completion: ((Bool) -> Void)? = nil) {
        guard let p = panel, p.filenameEditable, let field = p.filenameField else {
            completion?(false)
            return
        }
        authoredFilename = text
        filenameWriteGeneration += 1
        let generation = filenameWriteGeneration
        p.filename = text
        filenameWriteWork?.cancel()
        pendingFilenameWrite = text

        // Typing coalesces into one write after a short pause; Return/Esc write at once.
        let write = DispatchWorkItem { [weak self] in
            guard let self else { completion?(false); return }
            guard self.panel === p, self.filenameWriteGeneration == generation,
                  p.filename == text, immediate || self.bar.isFilenameEditing else {
                // Stale work item: pendingFilenameWrite is cleared here (early exit) and in
                // the completion below — NOT at dispatch, so reads stay guarded mid-write.
                if self.pendingFilenameWrite == text { self.pendingFilenameWrite = nil }
                completion?(false)
                return
            }
            NamaeQueue.filename.async {
                let set = AX.set(field, kAXValueAttribute, text as CFString)
                var committed = !commit
                if set && commit { committed = self.commitFilenameEdit(in: p, field: field, text: text) }
                // Only ask settability when the write failed: a timeout on a busy app is
                // transient and must not latch the field read-only for the dialog's lifetime.
                let stillSettable = set ? true : AX.isSettable(field, kAXValueAttribute)
                let value = AX.string(field, kAXValueAttribute)
                DispatchQueue.main.async {
                    var ok = false
                    defer {
                        if self.pendingFilenameWrite == text { self.pendingFilenameWrite = nil }
                        completion?(ok)
                    }
                    guard self.panel === p, let current = p.filenameField, CFEqual(current, field),
                          self.filenameWriteGeneration == generation, p.filename == text else { return }
                    guard set, let value else {
                        if stillSettable {
                            // Transient failure (busy app timeout): keep the field editable so
                            // the next keystroke can retry instead of latching read-only.
                            p.filename = value ?? text
                            self.bar.setFilename(value ?? text, editable: true, visible: true)
                            log("filename update failed (transient); field stays editable")
                        } else {
                            p.filenameEditable = false
                            self.bar.setFilename(value ?? text, editable: false, visible: true)
                            p.filename = value ?? text
                            log("filename update failed; field is not settable")
                        }
                        return
                    }
                    p.filename = value
                    if value != text {
                        self.bar.setFilename(value, editable: p.filenameEditable, visible: true)
                        log("filename was normalized by the Save dialog")
                    }
                    // The AX write landed, so the field shows the right name. If the editor
                    // commit keystrokes were skipped we still attempt the save: pressing the
                    // dialog's button makes the panel read the field as displayed. Aborting
                    // here only produced the "Enter blinks and does nothing" failure.
                    if !committed {
                        log("filename commit skipped; attempting Save with the written name")
                    }
                    ok = true
                }
            }
        }
        filenameWriteWork = write
        if immediate {
            write.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Timing.filenameWriteDelay, execute: write)
        }
    }

    func barSetFilename(_ text: String, immediate: Bool) {
        writeFilename(text, immediate: immediate)
    }

    /// Hides the bar before the dialog goes away. `hiddenUntil` lets frameTick bring it back if
    /// the dialog refuses to close (e.g. a validation error), so this is safe to do optimistically.
    private func hideForClosingDialog() {
        hiddenUntil = Date().addingTimeInterval(0.6)
        bar.hide()
    }

    /// First Return applies the name and presses the dialog's own Save button.
    func barCommitFilenameAndSave(_ text: String) {
        guard let p = panel else { return }
        bar.endFilenameEditing()
        hideForClosingDialog()
        writeFilename(text, immediate: true, commit: true) { [weak self] ok in
            guard let self, self.panel === p else { return }
            guard ok else {
                // Commit to the dialog's editor failed: saving now could revert the name.
                // The bar reappears once hiddenUntil lapses; shake it so the user retries.
                log("save aborted: filename could not be committed to the dialog")
                self.bar.flashError()
                return
            }
            self.pressButton(kAXDefaultButtonAttribute, in: p, label: "Save")
        }
    }

    /// First Escape cancels the Save dialog; no filename write is needed.
    func barCancelDialog() {
        guard let p = panel else { return }
        filenameWriteWork?.cancel()
        filenameWriteWork = nil
        pendingFilenameWrite = nil
        authoredFilename = nil
        bar.endFilenameEditing()
        hideForClosingDialog()
        pressButton(kAXCancelButtonAttribute, in: p, label: "Cancel")
    }

    /// Bounded search for an enabled button by title. Sheets often do not expose
    /// kAXDefaultButtonAttribute/kAXCancelButtonAttribute on the panel element itself
    /// (TextEdit sheets don't), while the button is right there in the subtree.
    private func findButton(in element: AXUIElement, titles: Set<String>) -> AXUIElement? {
        var budget = 300
        var found: AXUIElement?
        func walk(_ e: AXUIElement, depth: Int) {
            guard found == nil, budget > 0, depth < 12 else { return }
            budget -= 1
            let d = AX.multi(e, [kAXRoleAttribute, kAXTitleAttribute, kAXEnabledAttribute])
            if (d[kAXRoleAttribute] as? String) == "AXButton",
               let title = d[kAXTitleAttribute] as? String, titles.contains(title) {
                let enabled = (d[kAXEnabledAttribute] as? Bool) ?? true
                if enabled { found = e; return }
            }
            for child in AX.children(e, limit: 40) {
                walk(child, depth: depth + 1)
                if found != nil { return }
            }
        }
        walk(element, depth: 0)
        return found
    }

    private func pressButton(_ attribute: String, in p: FilePanel, label: String) {
        var pressed = false
        let button = AX.element(p.element, attribute)
            ?? findButton(in: p.element,
                          titles: label == "Save" ? SaveDialogFinder.saveButtons : ["Cancel"])
        if let button {
            let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
            pressed = result == .success
            log("pressed \(label) button (\(result.rawValue))")
        } else {
            log("\(label) button not found in dialog")
        }
        if !pressed {
            // Some apps expose the button but ignore AXPress; send the real key as a fallback.
            let code: CGKeyCode = label == "Save" ? Keys.ret : Keys.escape
            DispatchQueue.global().async {
                _ = AX.set(p.app, kAXFrontmostAttribute, kCFBooleanTrue as CFTypeRef)
                for _ in 0..<10 where NSWorkspace.shared.frontmostApplication?.processIdentifier != p.pid {
                    usleep(20_000)
                }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == p.pid
                Keys.post(code, to: front ? nil : p.pid)
                DispatchQueue.main.async { log("sent fallback key for \(label)") }
            }
        }
    }

    private func scanLocation() {
        guard let p = panel, !scanning else { return }
        scanning = true
        lastScan = Date()
        let previous = p.path
        let generation = scanGeneration
        // Early-stop hint: once a row matches the folder we already believe in, the walk can
        // stop — but only after at least one pop-up was seen (see Location.walk).
        let nameHint = p.popupValue
        // Hints for the small Save dialog, which only shows the folder's name.
        var rec = [String]()
        if let bid = NSRunningApplication(processIdentifier: p.pid)?.bundleIdentifier {
            if let last = (defaults.dictionary(forKey: Prefs.lastByApp) as? [String: String])?[bid] { rec.append(last) }
            if let root = CFPreferencesCopyAppValue("NSNavLastRootDirectory" as CFString, bid as CFString) as? String {
                rec.append((root as NSString).expandingTildeInPath)
            }
        }
        NamaeQueue.scan.async {
            let before = AX.calls
            let s = Location.scan(p.element, name: nameHint)
            let pop = Location.folderPopup(s)
            let path = Location.resolve(name: pop?.value, urls: s.urls, document: s.document,
                                        previous: previous, recents: rec)
            let how = s.urls.isEmpty ? "no item URLs" : "\(s.urls.count) item URLs"

            func finish(_ resolved: String?, _ detail: String) {
                DispatchQueue.main.async {
                    // Stale scan (dialog closed/replaced meanwhile): its flag was already
                    // reset by dropPanel/adopt; touching shared state here would steal the
                    // current scan's `scanning` flag or apply a previous dialog's folder.
                    guard self.scanGeneration == generation else { return }
                    self.scanning = false
                    self.lastScan = Date()
                    guard self.panel === p else { return }
                    if let el = pop?.element, !p.popupWatched || !(p.popup.map { CFEqual($0, el) } ?? false) {
                        self.panelWatcher?.watch(el, [kAXValueChangedNotification])
                        p.popupWatched = true
                    }
                    // Watch the other pop-ups too (File Format): their changes can rewrite the
                    // filename field from the app's own model.
                    for other in s.popups where !(pop.map { CFEqual($0.element, other.element) } ?? false) {
                        self.panelWatcher?.watch(other.element, [kAXValueChangedNotification])
                    }
                    p.popup = pop?.element
                    p.popupValue = pop?.value
                    if resolved != p.path {
                        log("folder: \(resolved ?? "unknown") (pop-up \"\(pop?.value ?? "-")\", \(detail), \(s.popups.count) pop-ups, \(AX.calls - before) requests)")
                    }
                    // While a navigation is in flight its own result owns p.path; a scan that
                    // started before it (Spotlight can lag 1.5s) must not overwrite it with
                    // the pre-navigation folder. The post-navigation rescans correct the rest.
                    guard !self.navigating else { return }
                    // Save dialogs can briefly expose an incomplete AX tree during UI updates.
                    // Keep the last confirmed folder as the navigation base until a newer location is resolved.
                    let displayedPath = resolved ?? previous ?? self.lastKnownPath
                    if let displayedPath {
                        p.path = displayedPath
                        self.lastKnownPath = displayedPath
                        self.bar.setPathBar(displayedPath)
                    }
                }
            }

            // mdfind can block for 1.5 s on a busy Mac: isolate it so a folder lookup cannot
            // delay the filename read or the search for the next dialog.
            if path == nil, let name = pop?.value {
                NamaeQueue.spotlight.async {
                    let t = Date()
                    let found = Location.spotlightFolder(named: name, previous: previous)
                    let detail = how + (found != nil ? ", found with Spotlight" : ", not found with Spotlight")
                        + String(format: " in %.1f s", Date().timeIntervalSince(t))
                    finish(found, detail)
                }
                return
            }
            finish(path, how)
        }
    }

    // MARK: Moving the dialog

    private func navigate(_ target: String) {
        guard let p = panel else { return }
        guard !navigating else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target, isDirectory: &isDir) else {
            log("go: no such folder \(target)")
            bar.flashError()
            return
        }
        // Flush any debounced typing first (a quiet resign would suppress the end-editing
        // write and lose the last keystrokes), then let the dialog's controls take over.
        bar.finishFilenameEditing()
        let folder = isDir.boolValue ? target : (target as NSString).deletingLastPathComponent
        let goal = folder
        navigating = true
        Navigator.go(to: goal, panel: p) { ok, note in
            self.navigating = false
            log("go \(goal): \(ok ? "ok" : "FAILED") (\(note))")
            if ok {
                if self.panel === p {
                    p.path = folder
                    self.bar.setPathBar(folder)
                }
            } else {
                self.bar.flashError()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard self.panel === p else { return }
                self.scanLocation()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard self.panel === p else { return }
                self.scanLocation()
            }
        }
    }

    // MARK: BarDelegate

    func barNavigate(to path: String) {
        navigate(path)
    }

    func barUp() {
        guard let cur = panel?.path, cur != "/" else { NSSound.beep(); return }
        navigate((cur as NSString).deletingLastPathComponent)
    }

    func barDrop(_ url: URL) {
        navigate(url.path)
    }

    // MARK: Check for Updates

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.2"
    }

    /// Manual only: asks GitHub for the latest release, never polls in the background.
    private func checkForUpdates() {
        guard !updateCheckInFlight else { return }
        updateCheckInFlight = true
        log("checking for updates (current version \(appVersion))")
        guard let url = URL(string: "https://api.github.com/repos/ryadhiprasetya/Namae/releases/latest") else {
            updateCheckInFlight = false
            return
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Namae \(appVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.finishUpdateCheck(data: data, response: response, error: error)
            }
        }.resume()
    }

    private func finishUpdateCheck(data: Data?, response: URLResponse?, error: Error?) {
        updateCheckInFlight = false
        func alert(_ title: String, _ text: String, buttons: [String]) -> NSAlert {
            let a = NSAlert()
            a.messageText = title
            a.informativeText = text
            for button in buttons { a.addButton(withTitle: button) }
            a.alertStyle = .informational
            NSApp.activate(ignoringOtherApps: true)
            return a
        }
        guard error == nil, let data,
              let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              let tag = release.tagName else {
            let status = (response as? HTTPURLResponse)?.statusCode
            log("update check failed (status \(status.map(String.init) ?? "-"), \(error?.localizedDescription ?? "bad response"))")
            _ = alert("Couldn't check for updates",
                      "Namae couldn't reach GitHub just now. Check your connection and try again later.",
                      buttons: ["OK"]).runModal()
            return
        }
        let latest = UpdateVersion.normalized(tag)
        guard UpdateVersion.isNewer(latest, than: appVersion) else {
            log("update check: already up to date (\(appVersion))")
            _ = alert("You're up to date",
                      "Namae \(appVersion) is the latest version.",
                      buttons: ["OK"]).runModal()
            return
        }
        log("update available: \(latest) (current \(appVersion))")
        let a = alert("Update available",
                      "Namae \(latest) is available — you have \(appVersion). Download it now?",
                      buttons: ["Download Update", "Later"])
        guard a.runModal() == .alertFirstButtonReturn,
              let link = release.downloadURLString, let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
        log("opened download page: \(link)")
    }

    // MARK: Menu

    /// Adding a future setting (font size, background colour, …) is just another entry here.
    private func menuEntries() -> [MenuEntry] {
        var items: [MenuEntry] = []
        if !trusted {
            items.append(.action("Grant Accessibility Access…") { [weak self] in self?.openAccessibility() })
            items.append(.separator)
        }
        // Fixed labels; the checkmark is the only state indicator.
        items.append(.toggle("Show Namae", isOn: enabled) { [weak self] in
            self?.toggleEnabled()
        })
        items.append(.toggle("Show Path Bar", isOn: !bar.isPathBarHidden) { [weak self] in
            guard let self else { return }
            self.bar.setPathBarHidden(!self.bar.isPathBarHidden)
        })
        items.append(.toggle("Word Wrap", isOn: bar.isWordWrapEnabled) { [weak self] in
            guard let self else { return }
            self.bar.setWordWrap(!self.bar.isWordWrapEnabled)
        })
        let originalPlacement = bar.placement
        items.append(.choice("Position",
                             options: ["Below Save Dialog", "Above Save Dialog"],
                             selected: originalPlacement == .below ? "Below Save Dialog" : "Above Save Dialog",
                             { [weak self] choice in
                                 self?.bar.setPlacement(choice == "Above Save Dialog" ? .above : .below)
                             },
                             preview: { [weak self] choice in
                                 self?.bar.setPlacement(choice == "Above Save Dialog" ? .above : .below, persist: false)
                             },
                             restore: { [weak self] in self?.bar.setPlacement(originalPlacement, persist: false) }))

        let originalTextSize = bar.textSize
        items.append(.choice("Text Size",
                             options: ["Small", "Regular", "Large"],
                             selected: originalTextSize.rawValue.capitalized,
                             { [weak self] choice in
                                 self?.bar.setTextSize(BarTextSize(rawValue: choice.lowercased()) ?? .regular)
                             },
                             preview: { [weak self] choice in
                                 guard let size = BarTextSize(rawValue: choice.lowercased()) else { return }
                                 self?.bar.setTextSize(size, persist: false)
                             },
                             restore: { [weak self] in self?.bar.setTextSize(originalTextSize, persist: false) }))

        let originalTheme = bar.theme
        items.append(.choice("Theme",
                             options: BarTheme.allCases.map(\.displayName),
                             selected: originalTheme.displayName,
                             { [weak self] choice in
                                 guard let self,
                                       let theme = BarTheme.allCases.first(where: { $0.displayName == choice }) else { return }
                                 self.bar.setTheme(theme)
                             },
                             preview: { [weak self] choice in
                                 guard let self,
                                       let theme = BarTheme.allCases.first(where: { $0.displayName == choice }) else { return }
                                 self.bar.setTheme(theme, persist: false)
                             },
                             restore: { [weak self] in self?.bar.setTheme(originalTheme, persist: false) }))
        if !startedByInstallScript {
            items.append(.toggle("Open at Login", isOn: SMAppService.mainApp.status == .enabled) { [weak self] in
                self?.toggleLoginItem()
            })
        }
        if updateCheckInFlight {
            items.append(.action("Checking for Updates…") {})
        } else {
            items.append(.action("Check for Updates") { [weak self] in self?.checkForUpdates() })
        }
        items.append(.separator)
        // Raw logs are a support/debug aid, not a user-facing feature. Show only in debug mode.
        if defaults.bool(forKey: Prefs.debug) {
            items.append(.action("Open Log") { [weak self] in self?.openLog() })
        }
        items.append(.action("Quit Namae", key: "q") { [weak self] in self?.quit() })
        return items
    }

    // MARK: Installed from the DMG

    /// Opened straight from the disk image (or a quarantined Downloads copy macOS runs from a
    /// temporary place): ask to move it to Applications first, so the login item and the
    /// Accessibility permission point at the right copy.
    private func runningFromApplications() -> Bool {
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Namae to Applications first"
        alert.informativeText = "Drag Namae into the Applications folder (in the window it came in), then open it from Applications."
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
        return false
    }

    /// First start of a DMG install: start at login from now on (shown in System Settings > Login Items).
    private func registerLoginItemOnce() {
        guard !startedByInstallScript, !defaults.bool(forKey: Prefs.loginItemSet) else { return }
        defaults.set(true, forKey: Prefs.loginItemSet)
        do { try SMAppService.mainApp.register(); log("added to login items") }
        catch { log("couldn't add login item: \(error.localizedDescription)") }
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            log("login item change failed: \(error.localizedDescription)")
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        if !enabled {
            dropPanel()
        } else {
            // Re-arm detection: adoption zeroed findRetries and ids may be unchanged since
            // the dialog opened, so without this the same dialog would never be re-adopted.
            lastSnapshot = nil
            findRetries = max(findRetries, 3)
            scheduleCheck()
        }
        statusMenu.updateIcon()
    }
    @objc private func openAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func openLog() { NSWorkspace.shared.open(logURL) }
    @objc private func quit() {
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        globalMouseMonitor = nil
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        globalKeyMonitor = nil
        stopBusyPolling()
        appWatcher?.stop()
        appWatcher = nil
        NSApp.terminate(nil)
    }

    /// Test hooks: `local.namae.cmd` distributed notification with object "state", "up", "snap", …
    @objc private func debugCommand(_ note: Notification) {
        guard let cmd = note.object as? String else { return }
        log("command: \(cmd)")
        if cmd == "up" { barUp() }
        else if cmd.hasPrefix("pid:") { forcedPid = pid_t(cmd.dropFirst(4)); dropPanel() }
        else if cmd.hasPrefix("cmdkey:"), let code = CGKeyCode(cmd.dropFirst(7)) {
            // A real ⌘-keypress to test shortcuts in the bar; only when the bar has the keyboard,
            // so it can never land in another app.
            if bar.panel.isKeyWindow { Keys.post(code, flags: .maskCommand, to: nil) } else { log("cmdkey ignored: bar not focused") }
        }
        else if cmd == "close", let p = panel {
            // Press Cancel off the main thread so the bar keeps updating while the app responds.
            let element = p.element
            NamaeQueue.scan.async {
                if let button = AX.element(element, kAXCancelButtonAttribute) { AXUIElementPerformAction(button, kAXPressAction as CFString) }
            }
        }
        else if cmd == "snap" { bar.snapshot(to: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/Namae-snap.png")) }
        else if cmd == "axcount" { log("Accessibility requests sent so far: \(AX.calls)") }
        else if cmd == "probefind", let pid = frontPid() {
            // How many requests one dialog search costs in the front app (the old code did this every 0.5 s).
            NamaeQueue.scan.async {
                let before = AX.calls
                _ = SaveDialogFinder.find(pid: pid)
                let n = AX.calls - before
                DispatchQueue.main.async { log("one dialog search in pid \(pid) = \(n) requests") }
            }
        }
        else if cmd == "state" {
            let f = bar.panel.frame
            log("state: trusted=\(trusted) enabled=\(enabled) saveDialog=\(panel.map { "pid \($0.pid)" } ?? "none") path=\(panel?.path ?? "-") popup=\(panel?.popupValue ?? "-") bar=\(bar.visible ? "visible" : "hidden") at \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))")
        }
    }
}


if CommandLine.arguments.contains("--selftest") { exit(selfTest() ? 0 : 1) }

let me = NSRunningApplication.current
if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.namae")
    .contains(where: { $0.processIdentifier != me.processIdentifier }) {
    print("Namae is already running")
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
controller.start()
app.run()
