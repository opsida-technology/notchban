import AppKit

/// Notchban in the menu bar: a way in and out that does not hang on the pill. The app has no Dock icon and no app
/// menu, so a pill out of sight (another screen, a full-screen app) would otherwise leave Activity Monitor as the only
/// way to quit.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let app: Delegate

    init(app: Delegate) {
        self.app = app
        super.init()
        item.button?.image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Notchban")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// Built each time it opens, so the folder, the login item and a newer version are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(menu, "Open Board", key: "b", with: [.command, .option]) { $0.set(expanded: true) }
        add(menu, "Boards Folder: \((app.model.root.path as NSString).abbreviatingWithTildeInPath)…") { $0.model.chooseRoot() }
        add(menu, "Pair iPhone…") { $0.pairing.showWindow() }
        menu.addItem(.separator())
        if Updates.isApp {
            add(menu, "Open at Login", on: app.updates.atLogin) { $0.updates.setAtLogin(!$0.updates.atLogin) }
        }
        if let newer = app.updates.newer { add(menu, "Get Notchban \(newer)…") { _ in NSWorkspace.shared.open(Updates.page) } }
        add(menu, "About Notchban \(Updates.current)") { _ in NSWorkspace.shared.open(Updates.page) }
        menu.addItem(.separator())
        add(menu, "Quit Notchban", key: "q") { _ in NSApp.terminate(nil) }
    }

    private func add(_ menu: NSMenu, _ title: String, key: String = "", with modifiers: NSEvent.ModifierFlags = .command,
                     on: Bool = false, _ run: @escaping (Delegate) -> Void) {
        let entry = NSMenuItem(title: title, action: #selector(fire(_:)), keyEquivalent: key)
        entry.keyEquivalentModifierMask = modifiers
        entry.target = self
        entry.state = on ? .on : .off
        entry.representedObject = run
        menu.addItem(entry)
    }

    @objc private func fire(_ sender: NSMenuItem) {
        (sender.representedObject as? (Delegate) -> Void)?(app)
    }
}
