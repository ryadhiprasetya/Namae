import AppKit
import ApplicationServices

// Cheap, low-latency ways to follow another app's window.

/// Window positions straight from the window server. No message goes to the app, so it never
/// lags when the app is busy, and it knows the moment a window closes or is hidden.
enum WindowServer {
    /// The window-server id of the app's on-screen window with this frame (top-left coordinates).
    static func windowID(pid: pid_t, frame ax: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        var best: (id: CGWindowID, distance: CGFloat)?
        let allowService = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        for w in list {
            let owner = w[kCGWindowOwnerPID as String] as? pid_t
            // Sandboxed apps show their Save dialog from Apple's panel service, not their own pid.
            let service = allowService && isService(w)
            guard owner == pid || service,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let r = bounds(w) else { continue }
            let d = abs(r.minX - ax.minX) + abs(r.minY - ax.minY) + abs(r.width - ax.width) + abs(r.height - ax.height)
            if d < 6, d < (best?.distance ?? .greatestFiniteMagnitude) { best = (id, d) }
        }
        return best?.id
    }

    /// The window's frame while it is on screen; nil once it is closed, minimised or hidden.
    static func frame(of id: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let w = list.first,
              (w[kCGWindowIsOnscreen as String] as? Bool) == true else { return nil }
        return bounds(w)
    }

    /// One on-screen window, with the frame collected in the same cheap window-server call.
    struct Window: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    /// A cheap summary of the app's windows that could contain a Save dialog. Comparing it
    /// between looks shows when something new appeared — and carries its frame, so the bar can
    /// be placed without a single Accessibility call.
    struct Snapshot: Equatable {
        var windows: [Window] = []
        var ids: Set<CGWindowID> { Set(windows.map(\.id)) }

        /// Windows present now but not in `older`, front to back.
        func added(since older: Snapshot) -> [Window] {
            let known = Set(older.windows.map(\.id))
            return windows.filter { !known.contains($0.id) }
        }

        /// A plausible Save dialog that just appeared; nil when nothing usable is new.
        func newest(since older: Snapshot) -> Window? {
            added(since: older).first { $0.frame.width >= 300 && $0.frame.height >= 150 }
        }
    }

    static func snapshot(pid: pid_t) -> Snapshot {
        var snap = Snapshot()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return snap }
        let allowService = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        for w in list {   // front to back
            let owner = w[kCGWindowOwnerPID as String] as? pid_t
            // Sandboxed apps (Safari, …) show their file dialogs from Apple's panel service process.
            // Only the front app's service windows count: another app's dialog must never be ours.
            let service = allowService && isService(w)
            guard owner == pid || service,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0 || layer == 3 || layer == 8,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let r = bounds(w), r.width >= 300, r.height >= 150 else { continue }
            let window = Window(id: id, frame: r)
            if !snap.windows.contains(window) { snap.windows.append(window) }
        }
        return snap
    }

    /// True while a window at this frame is still on screen. Used when no window id could be
    /// matched, so a closing dialog hides the bar without waiting for an AX notification.
    static func hasWindow(pid: pid_t, near frame: CGRect, within tolerance: CGFloat = 8) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let allowService = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        return list.contains { w in
            let owner = w[kCGWindowOwnerPID as String] as? pid_t
            guard owner == pid || (allowService && isService(w)),
                  (w[kCGWindowIsOnscreen as String] as? Bool) != false,
                  let r = bounds(w) else { return false }
            // No size filter: a dialog resized below the detection threshold is still open.
            return matches(r, frame, tolerance: tolerance)
        }
    }

    private static func isService(_ w: [String: Any]) -> Bool {
        ((w[kCGWindowOwnerName as String] as? String) ?? "").contains("Panel Service")
    }

    static func matches(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) <= tolerance
    }

    private static func bounds(_ w: [String: Any]) -> CGRect? {
        guard let b = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: b as CFDictionary)
    }
}

/// Delivers an app's Accessibility notifications (window closed, title changed, …) on the main
/// thread, so Namae reacts to changes instead of asking over and over.
final class AXWatcher {
    private var observer: AXObserver?
    private var registrations: [(element: AXUIElement, name: String)] = []
    var handler: ((String, AXUIElement) -> Void)?

    init?(pid: pid_t) {
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, element, name, refcon in
            guard let refcon else { return }
            // Retain in a local for the call's duration: the handler may drop the panel,
            // whose teardown releases this watcher from inside its own callback.
            let watcher = Unmanaged<AXWatcher>.fromOpaque(refcon).takeUnretainedValue()
            watcher.handler?(name as String, element)
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return nil }
        observer = obs
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
    }

    func watch(_ element: AXUIElement, _ names: [String]) {
        guard let observer else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in names {
            guard !registrations.contains(where: { CFEqual($0.element, element) && $0.name == name }) else { continue }
            guard AXObserverAddNotification(observer, element, name as CFString, me) == .success else { continue }
            registrations.append((element, name))
        }
    }

    /// Drops registrations for an element that is gone, so long sessions don't accumulate dead
    /// observers and callbacks stop targeting destroyed controls.
    func unwatch(_ element: AXUIElement) {
        guard let observer else { return }
        var keep: [(element: AXUIElement, name: String)] = []
        for r in registrations {
            if CFEqual(r.element, element) {
                _ = AXObserverRemoveNotification(observer, r.element, r.name as CFString)
            } else {
                keep.append(r)
            }
        }
        registrations = keep
    }

    /// Removing notifications before dropping the observer keeps a replaced watcher from
    /// leaving callbacks registered against a deallocated object.
    func stop() {
        if let observer {
            for r in registrations {
                _ = AXObserverRemoveNotification(observer, r.element, r.name as CFString)
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        registrations.removeAll()
        observer = nil
    }

    deinit { stop() }
}

/// Calls `tick` while started: once per screen refresh while things move (a window being dragged
/// or animating), and only 10 times a second while everything is still, to save CPU.
final class FrameClock: NSObject {
    private let tick: () -> Void
    private var link: AnyObject?
    private var timer: Timer?
    private(set) var running = false
    private var fast = false
    private var fastUntil = Date.distantPast

    init(_ tick: @escaping () -> Void) { self.tick = tick }

    func start() {
        guard !running else { return }
        running = true
        boost(0.6)          // windows usually animate in: follow closely at first
    }

    func stop() {
        running = false
        fast = false
        stopLink()
        stopTimer()
    }

    /// Follow every screen refresh for at least this long (and for as long as the mouse is held).
    func boost(_ seconds: TimeInterval) {
        guard running else { return }
        fastUntil = max(fastUntil, Date().addingTimeInterval(seconds))
        guard !fast else { return }
        fast = true
        stopTimer()
        if #available(macOS 14.0, *), let screen = NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(frame))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    @objc private func frame() {
        tick()
        // Calm again (nothing held, boost over): drop to 10 checks a second.
        if running, fast, Date() > fastUntil, NSEvent.pressedMouseButtons & 1 == 0 {
            fast = false
            stopLink()
            stopTimer()
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stopLink() {
        if #available(macOS 14.0, *), let l = link as? CADisplayLink { l.invalidate() }
        link = nil
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
