import Foundation

/// All responsiveness knobs in one place. Tuning how fast Namae catches a dialog should not
/// require hunting through Controller.
enum Timing {
    /// Quiet mode: how often to glance at the window server.
    static let idlePoll: TimeInterval = 0.5
    /// Right after a click, app switch or new window: short burst so a dialog is caught at once.
    static let busyPoll: TimeInterval = 0.12
    static let busyWindow: TimeInterval = 1.5
    /// A newly appeared window deserves a short burst even when nothing else announced it.
    static let windowBurst: TimeInterval = 1.0
    /// Minimum gap between two expensive Accessibility searches.
    static let findGap: TimeInterval = 0.15
    /// How long an unresponsive app may hold up one Accessibility call. The search keeps the
    /// original 0.4 s (busy apps such as Illustrator need it); only the fire-and-forget watcher
    /// uses a shorter one.
    static let systemAXTimeout: TimeInterval = 0.5
    static let appAXTimeout: TimeInterval = 0.4
    static let watcherAXTimeout: TimeInterval = 0.2
    static let dialogAXTimeout: TimeInterval = 0.25
    /// Safety re-reads while a dialog stays open.
    static let locationRescan: TimeInterval = 15
    static let fallbackLocationPoll: TimeInterval = 0.6
    static let filenamePoll: TimeInterval = 0.5
    static let filenameWriteDelay: TimeInterval = 0.10
    static let windowMatchRetry: TimeInterval = 0.3
    /// Only used for windows that never get a window-server id; avoid a stream of AX reads.
    static let frameFallbackPoll: TimeInterval = 0.25
}

/// Dedicated queues: a slow folder scan must never delay the search for a new dialog.
enum NamaeQueue {
    /// Dialog detection (short, latency-critical).
    static let find = DispatchQueue(label: "Namae.find", qos: .userInitiated)
    /// Folder and filename tree walks (can be slow; never on the main thread).
    static let scan = DispatchQueue(label: "Namae.scan", qos: .utility)
    /// `mdfind` can take up to 1.5 s on a busy Mac; isolated so it cannot delay a filename read.
    static let spotlight = DispatchQueue(label: "Namae.spotlight", qos: .utility)
    /// Filename field writes and read-backs.
    static let filename = DispatchQueue(label: "Namae.filename", qos: .userInitiated)
    /// Click hit-testing, so it does not queue behind a scan.
    static let hitTest = DispatchQueue(label: "Namae.hit", qos: .utility)
}

/// One-line measurement for the responsiveness logs.
struct Stopwatch {
    let started = Date()
    let axBefore = AX.calls

    var elapsed: String { String(format: "%.2f", Date().timeIntervalSince(started)) }
    var requests: Int { AX.calls - axBefore }
}
