// The menu bar item and the main menu.
import AppKit
import SwiftUI
import TalkspunModel
import TalkspunUI

final class MenuBar: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let open: () -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: AppModel, open: @escaping () -> Void) {
        self.model = model
        self.open = open
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        self.item.menu = menu
        track { [weak self] in
            let image = MenuBarIcon.image(for: model.phase, level: model.phase == .listening ? model.levels.last ?? 0 : 0)
            guard let button = self?.item.button, button.image !== image else { return }
            button.image = image
            button.toolTip = image.accessibilityDescription
        }
    }

    /// Built when it opens, so it never shows old text.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let recording = self.model.phase == .starting || self.model.phase == .listening
        let caps = self.model.preferences.shortcut.keycaps.joined(separator: " ")
        self.add(recording ? "Stop dictation" : "Start dictation", to: menu, enabled: recording || self.model.canDictate, detail: caps) { [model] in
            model.actions.toggleDictation()
        }
        if recording { self.add("Cancel dictation", to: menu, detail: "Esc") { [model] in model.actions.cancelDictation() } }
        if !self.model.canDictate || self.model.typing != .granted { self.add("Finish setup…", to: menu, run: self.open) }
        menu.addItem(.separator())
        if let latest = self.model.latest ?? self.model.transcripts.first {
            self.add("Copy “\(Self.short(latest.text))”", to: menu) { [model] in model.actions.copy(latest.text) }
            menu.addItem(.separator())
        }
        self.add("Open \(Brand.name)", to: menu, run: self.open)
        self.add("Settings…", to: menu) { [model, open] in
            model.page = .settings
            open()
        }
        menu.addItem(.separator())
        self.add("Quit \(Brand.name)", to: menu) { NSApp.terminate(nil) }
    }

    private func add(_ title: String, to menu: NSMenu, enabled: Bool = true, detail: String? = nil, run: @escaping () -> Void) {
        let item = ActionItem(title: title, run: run)
        item.isEnabled = enabled
        // The shortcut is global and may be a lone modifier, which a menu cannot show as its own key.
        if let detail { item.badge = NSMenuItemBadge(string: detail) }
        menu.addItem(item)
    }

    private static func short(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.count > 36 ? line.prefix(34).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(self.fire), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { self.run() }
}

enum RootHost {
    static func make(_ model: AppModel) -> NSViewController {
        let host = NSHostingController(rootView: RootView(model: model))
        // The window decides its size, not the content.
        host.sizingOptions = []
        return host
    }
}

/// Copy, paste, undo and the window commands only work with a real menu behind them.
enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        self.add("", to: bar, [
            ("About \(Brand.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", nil), nil,
            ("Hide \(Brand.name)", #selector(NSApplication.hide(_:)), "h", nil),
            ("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), nil,
            ("Quit \(Brand.name)", #selector(NSApplication.terminate(_:)), "q", nil),
        ])
        self.add("Edit", to: bar, [
            ("Undo", Selector(("undo:")), "z", nil), ("Redo", Selector(("redo:")), "z", [.command, .shift]), nil,
            ("Cut", #selector(NSText.cut(_:)), "x", nil), ("Copy", #selector(NSText.copy(_:)), "c", nil),
            ("Paste", #selector(NSText.paste(_:)), "v", nil), ("Select All", #selector(NSText.selectAll(_:)), "a", nil),
        ])
        let window = self.add("Window", to: bar, [
            ("Close", #selector(NSWindow.performClose(_:)), "w", nil), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", nil),
            ("Zoom", #selector(NSWindow.performZoom(_:)), "", nil), nil,
            ("\(Brand.name) Window", #selector(AppDelegate.showWindow(_:)), "0", nil),
        ])
        NSApplication.shared.windowsMenu = window
        return bar
    }

    @discardableResult
    private static func add(_ title: String, to bar: NSMenu, _ rows: [(String, Selector, String, NSEvent.ModifierFlags?)?]) -> NSMenu {
        let menu = NSMenu(title: title)
        for row in rows {
            guard let (name, action, key, modifiers) = row else { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
            if let modifiers { item.keyEquivalentModifierMask = modifiers }
        }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        bar.addItem(holder)
        return menu
    }
}
