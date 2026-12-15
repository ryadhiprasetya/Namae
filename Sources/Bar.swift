import AppKit

// The floating filename bar that sits on top of a Save dialog.

protocol BarDelegate: AnyObject {
    func barNavigate(to path: String)
    func barDrop(_ url: URL)
    func barSetFilename(_ text: String, immediate: Bool)
    func barCommitFilenameAndSave(_ text: String)
    func barCancelDialog()
}

/// Where the floating bar sits relative to the Save dialog.
enum PanelPlacement: String {
    case below
    case above
}

enum BarTextSize: String {
    case small, regular, large

    var filename: CGFloat {
        switch self { case .small: return 12; case .regular: return 13; case .large: return 15 }
    }
    var path: CGFloat {
        switch self { case .small: return 10; case .regular: return 11; case .large: return 13 }
    }
    var icon: CGFloat {
        switch self { case .small: return 12; case .regular: return 14; case .large: return 16 }
    }
}

private func themeColor(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Palettes follow `cristipufu/strata-files`: published schemes use their exact stated light/dark
/// surfaces; Midnight and Rose use Strata's seed derivation. Strata's rule is black text on light
/// surfaces and white text on dark ones — derived from luminance, never hard-coded per theme.
enum BarTheme: String, CaseIterable {
    // Ordered like Strata's theme catalog (its `order` field), System first.
    case system, graphite, blue, green, purple, sand, teal, rose, amber, slate,
         sage, coral, plum, ice, midnight, catppuccin, dracula, tokyoNight

    enum Appearance { case light, dark }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .graphite: return "Graphite"
        case .blue: return "Blue"
        case .green: return "Green"
        case .purple: return "Purple"
        case .sand: return "Sand"
        case .teal: return "Teal"
        case .rose: return "Rose"
        case .amber: return "Amber"
        case .slate: return "Slate"
        case .sage: return "Sage"
        case .coral: return "Coral"
        case .plum: return "Plum"
        case .ice: return "Ice"
        case .midnight: return "Midnight"
        case .catppuccin: return "Catppuccin"
        case .dracula: return "Dracula"
        case .tokyoNight: return "Tokyo Night"
        }
    }

    struct Palette {
        let panel: NSColor
        let panelBorder: NSColor
        let field: NSColor
        let fieldBorder: NSColor
        let fieldText: NSColor
        let placeholder: NSColor
        let pathText: NSColor
        let pathSubtle: NSColor
        let caret: NSColor
        let selection: NSColor
        let selectedText: NSColor
    }

    private struct Surfaces {
        let content: NSColor
        let sidebar: NSColor
        let preview: NSColor
        let chrome: NSColor
        let selection: NSColor
        let accent: NSColor
    }

    private struct Seed {
        let red: CGFloat, green: CGFloat, blue: CGFloat
        let tintStrength: CGFloat
        let lightShift: CGFloat
        let darkShift: CGFloat
    }

    /// Exact `seed`, `tintStrength` and `lightnessShift` from Strata's bundled JSON files.
    private var seed: Seed? {
        func make(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ strength: CGFloat,
                  _ light: CGFloat, _ dark: CGFloat) -> Seed {
            Seed(red: r, green: g, blue: b, tintStrength: strength, lightShift: light, darkShift: dark)
        }
        switch self {
        case .graphite: return make(0.39, 0.39, 0.39, 1, 0, 0)
        case .blue: return make(0.38, 0.44, 0.67, 1, 0, 0)
        case .green: return make(0.46, 0.65, 0.32, 1, 0, 0)
        case .purple: return make(0.5, 0.33, 0.67, 1, 0, 0)
        case .sand: return make(0.69, 0.43, 0.19, 1, 0, 0)
        case .teal: return make(0.28, 0.52, 0.54, 1, 0, 0)
        case .rose: return make(0.74, 0.34, 0.37, 1, 0, 0)
        case .amber: return make(0.72, 0.56, 0.16, 1, 0, 0)
        case .slate: return make(0.39, 0.46, 0.55, 0.25, 0, -0.04)
        case .sage: return make(0.43, 0.57, 0.47, 0.45, 0, 0)
        case .coral: return make(0.8, 0.43, 0.34, 0.75, 0, 0)
        case .plum: return make(0.57, 0.34, 0.52, 0.7, 0, 0)
        case .ice: return make(0.27, 0.55, 0.66, 0.55, 0.02, 0)
        case .midnight: return make(0.22, 0.31, 0.5, 1.05, 0.02, -0.11)
        default: return nil   // system + the three published schemes
        }
    }

    /// Published schemes: exact values from Strata's `Sources/Strata/App/Themes/*.json`.
    private func stated(_ appearance: Appearance) -> Surfaces? {
        switch (self, appearance) {
        case (.catppuccin, .light):
            return Surfaces(content: themeColor(0xeff1f5), sidebar: themeColor(0xe6e9ef),
                            preview: themeColor(0xeff1f5), chrome: themeColor(0xccd0da),
                            selection: themeColor(0xd8c9f4), accent: themeColor(0x702fc5))
        case (.catppuccin, .dark):
            return Surfaces(content: themeColor(0x1e1e2e), sidebar: themeColor(0x181825),
                            preview: themeColor(0x11111b), chrome: themeColor(0x313244),
                            selection: themeColor(0x5b4e74), accent: themeColor(0xcba6f7))
        case (.dracula, .light):
            return Surfaces(content: themeColor(0xfffbeb), sidebar: themeColor(0xece9df),
                            preview: themeColor(0xfffbeb), chrome: themeColor(0xdedccf),
                            selection: themeColor(0xebc8c8), accent: themeColor(0xa3144d))
        case (.dracula, .dark):
            return Surfaces(content: themeColor(0x282a36), sidebar: themeColor(0x21222c),
                            preview: themeColor(0x191a21), chrome: themeColor(0x343746),
                            selection: themeColor(0x734668), accent: themeColor(0xff79c6))
        case (.tokyoNight, .light):
            return Surfaces(content: themeColor(0xe1e2e7), sidebar: themeColor(0xd0d5e3),
                            preview: themeColor(0xe1e2e7), chrome: themeColor(0xc4c8da),
                            selection: themeColor(0xb7c1e3), accent: themeColor(0x1d5095))
        case (.tokyoNight, .dark):
            return Surfaces(content: themeColor(0x1a1b26), sidebar: themeColor(0x16161e),
                            preview: themeColor(0x0c0e14), chrome: themeColor(0x292e42),
                            selection: themeColor(0x283457), accent: themeColor(0x7aa2f7))
        default: return nil
        }
    }

    /// Port of Strata's ColorTheme.surface / selectionRGB / accentColor for seed-based themes.
    private func derived(_ appearance: Appearance) -> Surfaces? {
        guard let s = seed else { return nil }
        let dark = appearance == .dark
        let maxC = max(s.red, s.green, s.blue), minC = min(s.red, s.green, s.blue)
        let chroma = maxC - minC
        var hue: CGFloat = 0
        if chroma > 0.0001 {
            if maxC == s.red { hue = ((s.green - s.blue) / chroma).truncatingRemainder(dividingBy: 6) }
            else if maxC == s.green { hue = (s.blue - s.red) / chroma + 2 }
            else { hue = (s.red - s.green) / chroma + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let baseSaturation: CGFloat = chroma < 0.025 ? 0 : (dark ? 0.33 : 0.40) * s.tintStrength
        // Namae lifts light-mode saturation a little; pale derived themes were too washed out on
        // a white Save dialog. Strata's dark values stay untouched.
        let saturation = dark ? baseSaturation : min(baseSaturation * 1.5, 0.70)

        func surface(darkLevel: CGFloat, lightLevel: CGFloat) -> NSColor {
            var level = dark ? darkLevel : lightLevel
            if dark, chroma < 0.025 { level -= 0.10 }
            level = min(max(level + (dark ? s.darkShift : s.lightShift), 0), 1)
            let c = (1 - abs(2 * level - 1)) * saturation
            let x = c * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
            let m = level - c / 2
            let rgb: (CGFloat, CGFloat, CGFloat)
            switch hue * 6 {
            case ..<1: rgb = (c, x, 0)
            case ..<2: rgb = (x, c, 0)
            case ..<3: rgb = (0, c, x)
            case ..<4: rgb = (0, x, c)
            case ..<5: rgb = (x, 0, c)
            default: rgb = (c, 0, x)
            }
            return NSColor(srgbRed: rgb.0 + m, green: rgb.1 + m, blue: rgb.2 + m, alpha: 1)
        }

        var selected: (CGFloat, CGFloat, CGFloat) = (s.red, s.green, s.blue)
        func selectedLuminance(_ v: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
            func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(v.0) + 0.7152 * linear(v.1) + 0.0722 * linear(v.2)
        }
        while selectedLuminance(selected) > 0.12 {
            selected = (selected.0 * 0.94, selected.1 * 0.94, selected.2 * 0.94)
        }

        let content = surface(darkLevel: 0.29, lightLevel: 0.90)
        let sidebar = surface(darkLevel: 0.31, lightLevel: 0.85)
        let preview = surface(darkLevel: 0.26, lightLevel: 0.92)
        let chrome = surface(darkLevel: 0.33, lightLevel: 0.80)

        let selection: NSColor
        if dark {
            selection = NSColor(srgbRed: selected.0, green: selected.1, blue: selected.2, alpha: 1)
        } else if let srgb = chrome.usingColorSpace(.sRGB) {
            selection = NSColor(srgbRed: srgb.redComponent * 0.92,
                                green: srgb.greenComponent * 0.92,
                                blue: srgb.blueComponent * 0.92, alpha: 1)
        } else {
            selection = chrome
        }
        let lift: CGFloat = dark ? 0.90 : 0
        let scale: CGFloat = dark ? 1 : 0.80
        let accent = NSColor(srgbRed: (selected.0 + (1 - selected.0) * lift) * scale,
                             green: (selected.1 + (1 - selected.1) * lift) * scale,
                             blue: (selected.2 + (1 - selected.2) * lift) * scale, alpha: 1)

        return Surfaces(content: content, sidebar: sidebar, preview: preview, chrome: chrome,
                        selection: selection, accent: accent)
    }

    /// Strata's ink rule: black on light surfaces, white on dark ones, at its documented alpha.
    private func ink(on surface: NSColor, primary: Bool) -> NSColor {
        let l = ColorContrast.luminance(surface)
        let alpha: CGFloat = l >= 0.4 ? (primary ? 0.92 : 0.6) : (primary ? 1 : 0.75)
        return NSColor(white: l >= 0.4 ? 0 : 1, alpha: alpha)
    }

    /// A small accent lift for every light surface. It keeps Strata's hue and hierarchy but makes
    /// the tint visible against a white Save dialog. Dark mode is left exactly as Strata made it.
    private func visibleLight(_ s: Surfaces) -> Surfaces {
        func mix(_ color: NSColor, _ accent: NSColor, _ fraction: CGFloat) -> NSColor {
            guard let a = color.usingColorSpace(.sRGB), let b = accent.usingColorSpace(.sRGB) else { return color }
            return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * fraction,
                           green: a.greenComponent + (b.greenComponent - a.greenComponent) * fraction,
                           blue: a.blueComponent + (b.blueComponent - a.blueComponent) * fraction, alpha: 1)
        }
        return Surfaces(content: mix(s.content, s.accent, 0.18),
                        sidebar: mix(s.sidebar, s.accent, 0.18),
                        preview: mix(s.preview, s.accent, 0.14),
                        chrome: mix(s.chrome, s.accent, 0.18),
                        selection: s.selection, accent: s.accent)
    }

    /// nil only for System, which keeps AppKit's own colours and vibrancy.
    func palette(for appearance: Appearance) -> Palette? {
        if self == .system { return nil }
        let colors = stated(appearance) ?? derived(appearance)
        guard let raw = colors else { return nil }
        let s = appearance == .light ? visibleLight(raw) : raw
        return Palette(panel: s.content,
                       panelBorder: s.accent.withAlphaComponent(0.40),
                       field: s.preview,
                       fieldBorder: s.chrome,
                       fieldText: ink(on: s.preview, primary: true),
                       placeholder: ink(on: s.preview, primary: false),
                       pathText: ink(on: s.content, primary: true),
                       pathSubtle: ink(on: s.content, primary: false),
                       caret: s.accent,
                       selection: s.selection,
                       selectedText: ink(on: s.selection, primary: true))
    }

    /// The appearance macOS is actually using right now.
    static var currentAppearance: Appearance {
        let match = NSApp.effectiveAppearance.bestMatch(
            from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        return (match == .darkAqua || match == .accessibilityHighContrastDarkAqua) ? .dark : .light
    }
}

/// WCAG relative luminance / contrast ratio. Used by SelfTest to guarantee readable palettes.
enum ColorContrast {
    static func luminance(_ color: NSColor) -> CGFloat {
        guard let s = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(s.redComponent)
             + 0.7152 * linear(s.greenComponent)
             + 0.0722 * linear(s.blueComponent)
    }

    static func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// The clickable folder trail shown above the filename row.
enum PathBarTrail {
    static func items(for path: String?) -> [(title: String, path: String)] {
        guard let path, path.hasPrefix("/") else { return [] }
        let fm = FileManager.default
        var components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var items: [(title: String, path: String)] = []
        var current = "/"

        // A mounted volume is the start of its own trail: "Passport > Folder", not
        // "Macintosh HD > Volumes > Passport > Folder".
        if components.first == "Volumes", components.count >= 2 {
            current = "/Volumes/" + components[1]
            items.append((fm.displayName(atPath: current), current))
            components = Array(components.dropFirst(2))
        } else {
            items.append((fm.displayName(atPath: "/"), "/"))
        }

        for component in components {
            current = (current as NSString).appendingPathComponent(component)
            let name = fm.displayName(atPath: current)
            items.append((name.isEmpty ? component : name, current))
        }
        return items
    }
}

final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Namae has no menu bar, so the usual Edit-menu shortcuts are handled here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        var action: Selector?
        if flags == .command {
            switch key {
            case "x": action = #selector(NSText.cut(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "v": action = #selector(NSText.paste(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            case "z": action = Selector(("undo:"))
            default: break
            }
        } else if flags == [.command, .shift], key == "z" {
            action = Selector(("redo:"))
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Buttons react to the first click even though Namae is never the active app.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FilenameField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// How many visual lines a filename needs at a given width, measured with the same text layout
/// engine the field editor uses — so the panel height always matches what is drawn, including
/// long single words with no spaces.
enum FilenameLayout {
    /// Cap so a 255-byte name in a narrow dialog can never cover the whole screen.
    static let maxLines = 10
    /// Space taken from the field width by the bezel border and its inner text inset.
    static let textInset: CGFloat = 12

    static func lineHeight(for font: NSFont) -> CGFloat {
        max(font.ascender - font.descender + font.leading, font.pointSize * 1.23)
    }

    static func lineCount(text: String, font: NSFont, width: CGFloat) -> Int {
        guard !text.isEmpty, width > 0 else { return 1 }
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        // The caller already subtracts the real editor's insets; the default 5pt/side here
        // would double-count them and overestimate the line count near boundaries.
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var count = 0
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, _, _ in
            count += 1
        }
        return min(max(count, 1), maxLines)
    }

    static func rowHeight(lines: Int, font: NSFont, singleLine: CGFloat) -> CGFloat {
        singleLine + CGFloat(max(lines - 1, 0)) * lineHeight(for: font)
    }
}

/// Background that accepts folders dropped onto the Save-dialog bar.
final class DropView: NSVisualEffectView {
    var onDrop: ((URL) -> Void)?

    /// NSVisualEffectView rebuilds its backing layer; re-apply the mask after each update.
    override func updateLayer() {
        super.updateLayer()
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURL(sender) != nil ? .generic : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let u = fileURL(sender) else { return false }
        onDrop?(u)
        return true
    }
    private func fileURL(_ info: NSDraggingInfo) -> URL? {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }
}

final class Bar: NSObject, NSTextFieldDelegate {
    /// Single-line row: the field's own ~30pt height plus 9pt padding above and below,
    /// matching the 9pt left/right padding of the filename section.
    static let filenameRowHeight: CGFloat = 48
    static let pathBarRowHeight: CGFloat = 30

    let panel: BarPanel
    private let filenameField = FilenameField()
    private let filenameSection = NSStackView()
    private let pathBarSection = NSStackView()
    private let content = NSStackView()
    private let clip = NSView()
    private let background = DropView()
    private let tintView = NSView()
    weak var delegate: BarDelegate?
    private(set) var placement: PanelPlacement = UserDefaults.standard.string(forKey: Prefs.placement)
        .flatMap(PanelPlacement.init(rawValue:)) ?? .below
    private(set) var textSize: BarTextSize = UserDefaults.standard.string(forKey: Prefs.textSize)
        .flatMap(BarTextSize.init(rawValue:)) ?? .regular
    private(set) var theme: BarTheme = UserDefaults.standard.string(forKey: Prefs.theme)
        .flatMap(BarTheme.init(rawValue:)) ?? .system
    var isPathBarHidden: Bool { pathBarHidden }
    var isWordWrapEnabled: Bool { wordWrapEnabled }
    private(set) var visible = false
    private var lastFrame = NSRect.zero
    private var filenameRowHeightConstraint: NSLayoutConstraint!
    private var filenameFieldHeightConstraint: NSLayoutConstraint!
    private var pathBarRowHeightConstraint: NSLayoutConstraint!
    private var filenameRowVisible = false
    private var pathBarVisible = false
    private var pathBarHidden = UserDefaults.standard.bool(forKey: Prefs.hidePathBar)
        || UserDefaults.standard.bool(forKey: Prefs.legacyHidePathBar)
    private(set) var wordWrapEnabled = UserDefaults.standard.bool(forKey: Prefs.wordWrap)
    /// Cached wrap measurement: text, panel width and font size it was measured for.
    private var wrapCacheText = ""
    private var wrapCacheWidth: CGFloat = -1
    private var wrapCacheFontSize: CGFloat = -1
    private var wrapCacheLines = 1
    private var filenameText = ""
    private var applyingExternalFilename = false
    private var nativeSelectionAttributes: [NSAttributedString.Key: Any]?
    private var nativeInsertionPointColor: NSColor?
    private var currentPath: String?
    private var lastGoodPath: String?
    private var renderedPath: String?
    private var iconCache: [String: NSImage] = [:]

    /// The text actually on screen. While editing, the editor is authoritative — including
    /// when the user deleted everything (empty editor must measure as one line). After the
    /// editor resigns (clicking back into the dialog, navigating), the field's stringValue
    /// holds the final typed text, whereas the `filenameText` mirror only ever changes in
    /// `setFilename` — measuring from that stale mirror collapsed a wrapped name back to
    /// one line as soon as editing ended.
    private var currentFilenameText: String {
        let live = filenameField.stringValue
        if filenameField.currentEditor() != nil || !live.isEmpty { return live }
        return filenameText
    }

    private func wrappedLineCount(forPanelWidth width: CGFloat) -> Int {
        guard wordWrapEnabled, width > 0 else { return 1 }
        let text = currentFilenameText
        let font = filenameField.font ?? .systemFont(ofSize: textSize.filename)
        if text == wrapCacheText, width == wrapCacheWidth, font.pointSize == wrapCacheFontSize {
            return wrapCacheLines
        }
        let fieldWidth = max(width - filenameSection.edgeInsets.left - filenameSection.edgeInsets.right, 1)
        let lines = FilenameLayout.lineCount(text: text, font: font,
                                             width: max(fieldWidth - FilenameLayout.textInset, 1))
        wrapCacheText = text
        wrapCacheWidth = width
        wrapCacheFontSize = font.pointSize
        wrapCacheLines = lines
        return lines
    }

    private func filenameRowHeight(forPanelWidth width: CGFloat) -> CGFloat {
        guard filenameRowVisible else { return 0 }
        guard wordWrapEnabled else { return Bar.filenameRowHeight }
        let font = filenameField.font ?? .systemFont(ofSize: textSize.filename)
        return FilenameLayout.rowHeight(lines: wrappedLineCount(forPanelWidth: width),
                                        font: font, singleLine: Bar.filenameRowHeight)
    }

    /// Last dialog frame passed to `place`, so a height change can resize the panel in the
    /// same run-loop turn instead of leaving unsatisfiable constraints until the next tick.
    private var lastDialogFrame: CGRect?

    /// Syncs the row constraint with the text currently displayed, then re-places the panel
    /// at the new height immediately. Width 0 (before the first placement) falls back to the
    /// single-line height; `place` corrects it right after.
    private func updateFilenameRowHeight() {
        filenameRowHeightConstraint.constant = filenameRowHeight(forPanelWidth: panel.frame.width)
        filenameFieldHeightConstraint?.constant = max(filenameRowHeightConstraint.constant
            - filenameSection.edgeInsets.top - filenameSection.edgeInsets.bottom, 0)
        if visible, let frame = lastDialogFrame {
            place(near: frame)
        }
    }
    var isFilenameEditing: Bool { filenameField.currentEditor() != nil }

    override init() {
        panel = BarPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: Bar.filenameRowHeight),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        background.material = .windowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 11
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 1
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        background.autoresizingMask = [.width, .height]
        background.registerForDraggedTypes([.fileURL])
        background.onDrop = { [weak self] u in self?.delegate?.barDrop(u) }

        // Solid fill used by named themes. Hidden in System mode so the vibrancy material shows.
        tintView.wantsLayer = true
        tintView.isHidden = true
        tintView.autoresizingMask = [.width, .height]
        tintView.frame = background.bounds
        background.addSubview(tintView)

        // A separate clipping container guarantees that even sublayers owned by the
        // visual-effect view cannot paint over the rounded corners.
        clip.wantsLayer = true
        clip.layer?.cornerRadius = 11
        clip.layer?.masksToBounds = true
        panel.contentView = clip
        background.frame = clip.bounds
        clip.addSubview(background)

        pathBarSection.orientation = .horizontal
        // No stack spacing: the chevron holder owns the inter-folder gaps (2pt left, 4pt right).
        pathBarSection.spacing = 0
        // 12pt lines the trail up with the text inside the filename field's bezel.
        pathBarSection.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 1, right: 9)
        pathBarSection.alignment = .centerY
        pathBarSection.distribution = .fill
        pathBarSection.translatesAutoresizingMaskIntoConstraints = false
        pathBarSection.isHidden = true

        filenameSection.orientation = .horizontal
        filenameSection.spacing = 8
        // Uniform 9pt padding on all sides: top/bottom match the (already good) left/right.
        filenameSection.edgeInsets = NSEdgeInsets(top: 9, left: 9, bottom: 9, right: 9)
        filenameSection.alignment = .centerY
        filenameSection.distribution = .fill
        filenameSection.translatesAutoresizingMaskIntoConstraints = false

        content.orientation = .vertical
        // Both rows must stretch to the dialog's width so the trail can use all available space.
        content.alignment = .width
        content.spacing = 0
        content.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(content)
        applyRowOrder()
        pathBarRowHeightConstraint = pathBarSection.heightAnchor.constraint(equalToConstant: 0)
        filenameRowHeightConstraint = filenameSection.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            pathBarRowHeightConstraint,
            filenameRowHeightConstraint,
        ])
        filenameField.font = .systemFont(ofSize: textSize.filename)
        filenameField.controlSize = .regular
        filenameField.isEditable = true
        filenameField.isSelectable = true
        filenameField.isBezeled = true
        filenameField.bezelStyle = .roundedBezel
        filenameField.focusRingType = .default
        filenameField.delegate = self
        filenameField.placeholderString = "Filename from Save dialog"
        filenameField.toolTip = "Edit the filename used by the Save dialog"
        filenameField.setAccessibilityLabel("Filename in Save dialog")
        filenameSection.insertArrangedSubview(filenameField, at: 0)
        filenameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filenameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filenameSection.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filenameSection.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Created only now that the field is in the hierarchy, so activating it is safe.
        filenameFieldHeightConstraint = filenameField.heightAnchor.constraint(
            equalToConstant: Bar.filenameRowHeight - filenameSection.edgeInsets.top - filenameSection.edgeInsets.bottom)
        applyWordWrap()
        applyTheme()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(appearanceChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)
    }

    @objc private func appearanceChanged() { applyTheme() }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    /// Folder icons are surprisingly expensive to resolve repeatedly on every path refresh.
    func folderIcon(_ path: String, size: CGFloat) -> NSImage {
        let key = "\(Int(size)):\(path)"
        if let cached = iconCache[key] { return cached }
        if iconCache.count > 200 { iconCache.removeAll() }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: size, height: size)
        iconCache[key] = image
        return image
    }

    private func resignFilenameQuietly() {
        applyingExternalFilename = true
        panel.makeFirstResponder(nil)
        panel.resignKey()
        applyingExternalFilename = false
    }

    // MARK: Showing

    /// Docks the bar above or below the dialog, whichever the user picked.
    func place(near ax: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        let top = primary.frame.maxY
        let dlg = NSRect(x: ax.minX, y: top - ax.maxY, width: ax.width, height: ax.height)
        let gap: CGFloat = 12
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: dlg.midX, y: dlg.maxY - 2)) } ?? NSScreen.main ?? primary
        let vis = screen.visibleFrame
        // Match the Save dialog width so the rows resize with it.
        let w = min(dlg.width, vis.width)
        lastDialogFrame = ax
        // The height depends on the width when wrapping: measure for this dialog size, never
        // taller than the visible screen (the field clips the rest on very small displays) —
        // but never shorter than path row + one filename line, nonzero field included.
        let rowH = filenameRowHeight(forPanelWidth: w)
        let minH = (pathBarVisible ? Bar.pathBarRowHeight : 0) + Bar.filenameRowHeight
        var h = rowH + (pathBarVisible ? Bar.pathBarRowHeight : 0)
        h = min(h, max(vis.height - gap * 2, minH))
        filenameRowHeightConstraint.constant = min(rowH, max(h - (pathBarVisible ? Bar.pathBarRowHeight : 0), 0))
        filenameFieldHeightConstraint?.constant = max(filenameRowHeightConstraint.constant
            - filenameSection.edgeInsets.top - filenameSection.edgeInsets.bottom, 0)
        var y: CGFloat
        if placement == .above {
            y = dlg.maxY + gap
            if y + h > vis.maxY {
                y = dlg.minY - gap - h
                if y < vis.minY { y = dlg.maxY - h - gap }
            }
        } else {
            y = dlg.minY - gap - h
            if y < vis.minY {
                y = dlg.maxY + gap
                if y + h > vis.maxY { y = dlg.maxY - h - gap }
            }
        }
        var x = dlg.minX
        x = min(max(x, vis.minX), vis.maxX - w)
        let f = NSRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h)
        if f != lastFrame || panel.frame != f {
            lastFrame = f
            panel.setFrame(f, display: true)
        }
    }

    /// Menus call this; the two rows swap order to match the chosen placement.
    func setPlacement(_ new: PanelPlacement, persist: Bool = true) {
        guard placement != new else { return }
        placement = new
        if persist { UserDefaults.standard.set(new.rawValue, forKey: Prefs.placement) }
        applyRowOrder()
        lastFrame = .zero
    }

    func setTextSize(_ new: BarTextSize, persist: Bool = true) {
        guard textSize != new else { return }
        textSize = new
        if persist { UserDefaults.standard.set(new.rawValue, forKey: Prefs.textSize) }
        filenameField.font = .systemFont(ofSize: new.filename)
        renderedPath = nil        // force the path row to rebuild with the new font
        renderPathRow()
        updateFilenameRowHeight() // wrapped text reflows at the new size
        lastFrame = .zero
    }

    /// Word wrap turns the single-line scrolling field into a multi-line one: long names
    /// continue on the next line and the row (and panel) grow downward instead of scrolling.
    private func applyWordWrap() {
        if wordWrapEnabled {
            filenameField.usesSingleLineMode = false
            filenameField.maximumNumberOfLines = 0
            filenameField.cell?.wraps = true
            filenameField.cell?.isScrollable = false
            filenameField.lineBreakMode = .byWordWrapping
            // The field must fill the taller row, not float centered at its old height.
            // AppKit has no .fill alignment, so an explicit height constraint does the job.
            filenameSection.alignment = .top
            filenameFieldHeightConstraint?.isActive = true
        } else {
            filenameField.usesSingleLineMode = true
            filenameField.maximumNumberOfLines = 1
            filenameField.cell?.wraps = false
            filenameField.cell?.isScrollable = true
            filenameField.lineBreakMode = .byClipping
            filenameSection.alignment = .centerY
            filenameFieldHeightConstraint?.isActive = false
        }
    }

    func setWordWrap(_ enabled: Bool, persist: Bool = true) {
        guard wordWrapEnabled != enabled else { return }
        wordWrapEnabled = enabled
        if persist { UserDefaults.standard.set(enabled, forKey: Prefs.wordWrap) }
        applyWordWrap()
        wrapCacheWidth = -1     // force re-measurement at the panel's current width
        updateFilenameRowHeight()
        lastFrame = .zero       // re-place at the new height on the next tick
    }

    func setTheme(_ new: BarTheme, persist: Bool = true) {
        guard theme != new else { return }
        theme = new
        if persist { UserDefaults.standard.set(new.rawValue, forKey: Prefs.theme) }
        applyTheme()
        lastFrame = .zero
    }

    /// The palette for the appearance macOS is using now. Increase Contrast keeps native colours.
    private var currentPalette: BarTheme.Palette? {
        let hc = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua,
                                                         .accessibilityHighContrastAqua,
                                                         .accessibilityHighContrastDarkAqua])
               .map({ $0 == .accessibilityHighContrastAqua || $0 == .accessibilityHighContrastDarkAqua }) == true
        return hc ? nil : theme.palette(for: BarTheme.currentAppearance)
    }

    /// Applies the whole palette: panel fill + border, filename field, its text and placeholder,
    /// and the breadcrumb trail. System mode restores AppKit's own colours.
    private func applyTheme() {
        guard let p = currentPalette else {
            tintView.isHidden = true
            background.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            filenameField.textColor = .controlTextColor
            filenameField.backgroundColor = .controlBackgroundColor
            filenameField.placeholderAttributedString = NSAttributedString(
                string: "Filename from Save dialog",
                attributes: [.foregroundColor: NSColor.placeholderTextColor])
            filenameField.layer?.borderWidth = 0
            filenameField.layer?.borderColor = nil
            filenameField.layer?.cornerRadius = 0
            applyEditorAppearance(filenameField.currentEditor() as? NSTextView)
            renderedPath = nil
            renderPathRow()
            return
        }
        tintView.isHidden = false
        tintView.layer?.backgroundColor = p.panel.cgColor
        background.layer?.borderColor = p.panelBorder.cgColor
        filenameField.textColor = p.fieldText
        filenameField.backgroundColor = p.field
        filenameField.placeholderAttributedString = NSAttributedString(
            string: "Filename from Save dialog",
            attributes: [.foregroundColor: p.placeholder])
        filenameField.wantsLayer = true
        filenameField.layer?.borderWidth = 1
        filenameField.layer?.borderColor = p.fieldBorder.cgColor
        filenameField.layer?.cornerRadius = 6
        applyEditorAppearance(filenameField.currentEditor() as? NSTextView)
        renderedPath = nil
        renderPathRow()
    }

    /// Keep an active text editor in sync when the user previews or changes a theme.
    /// System mode uses AppKit's dynamic selection colors; named themes provide their own.
    private func applyEditorAppearance(_ editor: NSTextView?) {
        guard let editor else { return }
        if let p = currentPalette {
            editor.insertionPointColor = p.caret
            var attributes = editor.selectedTextAttributes
            attributes[.backgroundColor] = p.selection
            attributes[.foregroundColor] = p.selectedText
            editor.selectedTextAttributes = attributes
        } else {
            // Preserve AppKit's native selection appearance in System mode. Capture it before
            // the first named theme changes this shared field editor, then restore it on return.
            if let nativeSelectionAttributes {
                editor.selectedTextAttributes = nativeSelectionAttributes
            }
            if let nativeInsertionPointColor {
                editor.insertionPointColor = nativeInsertionPointColor
            }
        }
    }

    private func applyRowOrder() {
        for view in content.arrangedSubviews {
            content.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if placement == .above {
            content.addArrangedSubview(pathBarSection)
            content.addArrangedSubview(filenameSection)
        } else {
            content.addArrangedSubview(filenameSection)
            content.addArrangedSubview(pathBarSection)
        }
    }

    func show() {
        guard !visible else { return }
        visible = true
        panel.orderFrontRegardless()
    }

    func hide() {
        guard visible else { return }
        visible = false
        panel.orderOut(nil)
    }

    // MARK: Content

    /// Rebuilds the clickable path trail. A transient failed scan never blanks a folder we
    /// already know, and the row is only rebuilt when the folder actually changes.
    /// `reset` replaces the previous dialog's trail and its hint in one render.
    func setPathBar(_ path: String?, reset: Bool = false) {
        if let path { lastGoodPath = (path as NSString).standardizingPath }
        let effective = (path ?? lastGoodPath).map { ($0 as NSString).standardizingPath }
        currentPath = effective
        // A reset must render even when no folder is known yet (nil == nil).
        guard reset || effective != renderedPath else { return }
        renderPathRow()
    }

    /// Resets what is displayed without forgetting the last known folder.
    func clearPathRow() {
        currentPath = nil
        renderedPath = nil
        renderPathRow()
    }

    private func renderPathRow() {
        let displayPath = currentPath ?? lastGoodPath
        renderedPath = displayPath

        for view in pathBarSection.arrangedSubviews {
            pathBarSection.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let items = PathBarTrail.items(for: displayPath)
        if items.isEmpty {
            let label = NSTextField(labelWithString: "Folder unknown")
            label.font = .systemFont(ofSize: textSize.path)
            label.textColor = currentPalette?.pathSubtle ?? .secondaryLabelColor
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            pathBarSection.addArrangedSubview(label)
        } else {
            for (index, item) in items.enumerated() {
                if index > 0 {
                    // A fixed-width holder centers the glyph vertically with the buttons and
                    // owns the horizontal gaps (2pt left, 4pt right — see below).
                    let holder = NSView()
                    holder.translatesAutoresizingMaskIntoConstraints = false
                    holder.setContentHuggingPriority(.required, for: .horizontal)
                    // Same glyph size as before, but semibold and brighter so it does not fade.
                    // Holder width = glyph + 6pt of padding, glyph shifted 1pt left inside it:
                    // 2pt gap on the left, 4pt on the right (stack spacing is 0, see init).
                    let chevronColor = (currentPalette?.pathSubtle ?? .secondaryLabelColor)
                        .withAlphaComponent(0.9)
                    let chevronFont = NSFont.systemFont(ofSize: textSize.path, weight: .semibold)
                    let glyphWidth = ("›" as NSString).size(withAttributes: [.font: chevronFont]).width
                    let chevron = NSTextField(labelWithString: "›")
                    chevron.font = chevronFont
                    chevron.textColor = chevronColor
                    chevron.alignment = .center
                    chevron.translatesAutoresizingMaskIntoConstraints = false
                    holder.addSubview(chevron)
                    NSLayoutConstraint.activate([
                        holder.widthAnchor.constraint(equalToConstant: ceil(glyphWidth) + 6),
                        holder.heightAnchor.constraint(equalToConstant: 20),
                        chevron.centerXAnchor.constraint(equalTo: holder.centerXAnchor, constant: -1),
                        chevron.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                    ])
                    pathBarSection.addArrangedSubview(holder)
                }
                let isLast = index == items.count - 1
                let button = FirstClickButton(title: item.title, target: self,
                                              action: isLast ? nil : #selector(pathBarPressed(_:)))
                button.bezelStyle = .inline
                button.isBordered = false
                button.alignment = .left
                button.font = .systemFont(ofSize: textSize.path, weight: isLast ? .medium : .regular)
                button.contentTintColor = currentPalette?.pathText ?? .controlTextColor
                button.image = folderIcon(item.path, size: textSize.icon)
                button.imagePosition = .imageLeading
                button.imageScaling = .scaleProportionallyDown
                button.lineBreakMode = .byTruncatingTail
                button.toolTip = item.path
                button.identifier = NSUserInterfaceItemIdentifier(item.path)
                button.setContentHuggingPriority(.required, for: .horizontal)
                button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                pathBarSection.addArrangedSubview(button)
            }
        }

        // Absorb leftover width so the trail stays pinned left, like the filename field.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathBarSection.addArrangedSubview(spacer)
    }

    private func applyPathBarVisibility() {
        pathBarVisible = filenameRowVisible && !pathBarHidden
        pathBarSection.isHidden = !pathBarVisible
        pathBarRowHeightConstraint.constant = pathBarVisible ? Bar.pathBarRowHeight : 0
    }

    func setPathBarHidden(_ hidden: Bool) {
        guard pathBarHidden != hidden else { return }
        pathBarHidden = hidden
        UserDefaults.standard.set(hidden, forKey: Prefs.hidePathBar)
        UserDefaults.standard.removeObject(forKey: Prefs.legacyHidePathBar)
        lastFrame = .zero
        applyPathBarVisibility()
    }

    func setFilename(_ filename: String?, editable: Bool, visible: Bool, force: Bool = false) {
        let changedVisibility = filenameRowVisible != visible
        filenameRowVisible = visible
        filenameSection.isHidden = !visible
        filenameRowHeightConstraint.constant = visible ? Bar.filenameRowHeight : 0
        applyPathBarVisibility()
        if changedVisibility { lastFrame = .zero }
        if filenameField.isEditable != editable { filenameField.isEditable = editable }
        filenameField.isSelectable = true
        filenameField.alphaValue = editable ? 1 : 0.78
        filenameText = filename ?? ""
        if force {
            applyingExternalFilename = true
            // While the user is typing, the editor is authoritative. Never replace its string
            // or caret — doing that is what made text jump behind the extension.
            if filenameField.currentEditor() == nil {
                filenameField.stringValue = filenameText
            }
            applyingExternalFilename = false
        } else if filenameField.currentEditor() == nil || filenameField.stringValue == filenameText {
            filenameField.stringValue = filenameText
        }
        updateFilenameRowHeight()
        filenameField.toolTip = editable ? "Edit the filename used by the Save dialog" : "Filename is read-only in this Save dialog"
    }

    /// Takes over the keyboard from the dialog's own name field. The base name is selected,
    /// leaving the extension unselected, exactly like macOS does in a Save dialog.
    func focusFilename() {
        guard filenameRowVisible, filenameField.isEditable else { return }
        // The panel is nonactivating but can be key; key events must land here, not in the dialog.
        panel.makeKey()
        panel.makeFirstResponder(filenameField)
        guard let editor = filenameField.currentEditor() as? NSTextView else { return }
        if nativeSelectionAttributes == nil {
            nativeSelectionAttributes = editor.selectedTextAttributes
            nativeInsertionPointColor = editor.insertionPointColor
        }
        let text = editor.string as NSString
        let ext = text.pathExtension
        let length = ext.isEmpty ? text.length : max(text.length - ext.count - 1, 0)
        editor.setSelectedRange(NSRange(location: 0, length: length))
        applyEditorAppearance(editor)
        editor.setNeedsDisplay(editor.bounds)
    }

    /// Drops the filename editor's focus when the user returns to the native Save dialog.
    func endFilenameEditing() {
        guard filenameField.currentEditor() != nil || panel.isKeyWindow else { return }
        resignFilenameQuietly()
        // Re-measure now that the editor is gone: the displayed string is the field's
        // stringValue, and the row must keep matching it (wrapped names stay wrapped).
        updateFilenameRowHeight()
    }

    /// The editor's current text without resigning, so the controller can decide later
    /// whether a click into the dialog should flush it (see Controller.globalMouse).
    func captureFilenameEditingText() -> String? {
        (filenameField.currentEditor() as? NSTextView)?.string
    }

    /// Clicking back into the dialog must not lose text still inside Namae's debounce window.
    /// Resigning the editor suppresses `controlTextDidEndEditing`, so commit the final text first.
    func finishFilenameEditing() {
        guard let editor = filenameField.currentEditor() as? NSTextView else {
            endFilenameEditing()
            return
        }
        let text = editor.string
        delegate?.barSetFilename(text, immediate: true)
        endFilenameEditing()
    }

    func flashError() {
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0, -7, 6, -4, 3, 0]
        anim.duration = 0.32
        background.layer?.add(anim, forKey: "shake")
    }

    /// Renders the bar into a PNG (debug aid; needs no screen-recording permission).
    func snapshot(to url: URL) {
        guard let view = panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: Actions

    @objc private func pathBarPressed(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        delegate?.barNavigate(to: path)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if control === filenameField {
            switch sel {
            case #selector(NSResponder.insertNewline(_:)):
                delegate?.barCommitFilenameAndSave(filenameField.stringValue)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                delegate?.barCancelDialog()
                return true
            default:
                return false
            }
        }
        return false
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !applyingExternalFilename,
              let control = notification.object as? NSControl, control === filenameField else { return }
        // Multi-line mode must never let a real line break into the name (Return still means
        // Save via doCommandBy). Pasted line breaks become spaces, caret position preserved.
        if let editor = filenameField.currentEditor() as? NSTextView,
           editor.string.contains("\n") || editor.string.contains("\r") {
            let selection = editor.selectedRange()
            let cleaned = editor.string
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            applyingExternalFilename = true
            editor.string = cleaned
            let location = min(selection.location, (cleaned as NSString).length)
            editor.setSelectedRange(NSRange(location: location,
                                            length: min(selection.length, (cleaned as NSString).length - location)))
            applyingExternalFilename = false
        }
        // Keep the mirror in sync while typing, so post-edit measurement never sees a
        // stale (pre-typing) name again.
        filenameText = filenameField.stringValue
        delegate?.barSetFilename(filenameField.stringValue, immediate: false)
        updateFilenameRowHeight()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !applyingExternalFilename,
              let control = notification.object as? NSControl, control === filenameField else { return }
        filenameText = filenameField.stringValue
        delegate?.barSetFilename(filenameField.stringValue, immediate: true)
        updateFilenameRowHeight()
    }
}
