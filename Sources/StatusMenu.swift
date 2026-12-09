import AppKit
import ServiceManagement

/// A declarative menu description. Add a case here and Controller can offer new settings
/// (font size, background colour, …) without touching the menu plumbing again.
enum MenuEntry {
    case action(title: String, key: String, handler: () -> Void)
    case toggle(title: String, isOn: Bool, handler: () -> Void)
    case choice(title: String, options: [String], selected: String,
                handler: (String) -> Void, preview: ((String) -> Void)?, restore: (() -> Void)?)
    case separator

    static func action(_ title: String, key: String = "", _ handler: @escaping () -> Void) -> MenuEntry {
        .action(title: title, key: key, handler: handler)
    }

    static func toggle(_ title: String, isOn: Bool, _ handler: @escaping () -> Void) -> MenuEntry {
        .toggle(title: title, isOn: isOn, handler: handler)
    }

    /// `preview` runs on hover, `restore` undoes it when the highlight moves away. Neither is
    /// allowed to persist a preference — the handler is the only one that commits a choice.
    static func choice(_ title: String, options: [String], selected: String,
                       _ handler: @escaping (String) -> Void,
                       preview: ((String) -> Void)? = nil,
                       restore: (() -> Void)? = nil) -> MenuEntry {
        .choice(title: title, options: options, selected: selected,
                handler: handler, preview: preview, restore: restore)
    }
}

/// The small menu bar surface. It only renders `MenuEntry` values supplied by Controller.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let entries: () -> [MenuEntry]
    private var statusItem: NSStatusItem!
    private weak var rootMenu: NSMenu?
    private var handlers: [Int: () -> Void] = [:]
    private var previews: [Int: (String) -> Void] = [:]
    private var restores: [Int: () -> Void] = [:]
    private var previewValues: [Int: String] = [:]
    private var activePreview: Int?
    private var nextTag = 0

    init(entries: @escaping () -> [MenuEntry]) {
        self.entries = entries
    }

    func start() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        rootMenu = menu
        statusItem.menu = menu
        updateIcon()
    }

    func updateIcon() {
        let image = Bundle.main.url(forResource: "Namae-menubar-icon", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = "Namae — filenames with room to breathe"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Submenus share this delegate for hover previews. Only the status item's root menu
        // should be populated from the full entry list; rebuilding a submenu duplicates the root.
        guard menu === rootMenu else { return }
        handlers.removeAll()
        previews.removeAll()
        restores.removeAll()
        previewValues.removeAll()
        activePreview = nil
        nextTag = 0
        menu.removeAllItems()
        menu.autoenablesItems = false

        for entry in entries() {
            switch entry {
            case .separator:
                menu.addItem(.separator())

            case .action(let title, let key, let handler):
                menu.addItem(item(title, key: key, handler: handler))

            case .toggle(let title, let isOn, let handler):
                let item = item(title, handler: handler)
                item.state = isOn ? .on : .off
                menu.addItem(item)

            case .choice(let title, let options, let selected, let handler, let preview, let restore):
                let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                parent.isEnabled = !options.isEmpty
                let submenu = NSMenu()
                // Highlight callbacks are delivered to the menu that owns the item.
                // The root menu delegate alone does not see hover in this submenu.
                submenu.delegate = self
                submenu.autoenablesItems = false
                for option in options {
                    let child = item(option) { handler(option) }
                    child.state = option == selected ? .on : .off
                    if let preview {
                        previews[child.tag] = preview
                        previewValues[child.tag] = option
                        restores[child.tag] = restore ?? {}
                    }
                    submenu.addItem(child)
                }
                parent.submenu = submenu
                menu.addItem(parent)
            }
        }
    }

    /// Hover / arrow-key highlight: undo the previous preview, then apply this one.
    func menu(_ menu: NSMenu, highlight item: NSMenuItem) {
        endPreview()
        guard let preview = previews[item.tag], let value = previewValues[item.tag] else { return }
        preview(value)
        activePreview = item.tag
    }

    func menuDidClose(_ menu: NSMenu) { endPreview() }

    private func endPreview() {
        if let tag = activePreview, let restore = restores[tag] { restore() }
        activePreview = nil
    }

    private func item(_ title: String, key: String = "", handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: key)
        item.target = self
        nextTag += 1
        item.tag = nextTag
        handlers[nextTag] = handler
        return item
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        // A real selection wins: do not let menuDidClose undo it with the preview restore.
        activePreview = nil
        handlers[sender.tag]?()
    }
}
