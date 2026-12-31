// Talkspun lives in the menu bar. The window opens when it is needed and frees its memory when it closes.
import AppKit
import TalkspunCore
import TalkspunModel
import TalkspunUI

@main enum App {
    static func main() {
        // Two copies would type everything twice.
        guard !InstanceGuard.handOver() else { return }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = MainMenu.make()
        withExtendedLifetime(delegate) { app.run() }
    }

    /// TALKSPUN_FOLDER keeps a development build away from your real transcripts and settings.
    static var folder: URL {
        if let path = ProcessInfo.processInfo.environment["TALKSPUN_FOLDER"] { return URL(filePath: path, directoryHint: .isDirectory) }
        return URL.applicationSupportDirectory.appending(path: Brand.name)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller?
    private var menuBar: MenuBar?
    private var window: MainWindow?
    private var overlay: OverlayTimer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller: Controller
        do {
            controller = try Controller(folder: App.folder)
        } catch {
            let alert = NSAlert()
            alert.messageText = "\(Brand.name) cannot open its library"
            alert.informativeText = "\(error.localizedDescription)\n\nThe folder is \(App.folder.path(percentEncoded: false)). Nothing in it was changed."
            alert.runModal()
            return NSApp.terminate(nil)
        }
        let window = MainWindow(model: controller.model)
        self.controller = controller
        self.window = window
        self.menuBar = MenuBar(model: controller.model) { window.show() }
        self.overlay = OverlayTimer(model: controller.model)
        InstanceGuard.onHandOver { window.show() }
        // Opened by hand or for the first time: show the window. Opened at login: stay out of the way.
        if !controller.model.preferences.welcomed || !Self.openedAtLogin { window.show() }
    }

    func applicationDidBecomeActive(_ notification: Notification) { self.controller?.refreshSystem() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        self.window?.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A paste borrows the clipboard for a moment. Quitting in that moment must not lose what the user had copied.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller, controller.hasClipboard else { return .terminateNow }
        Task {
            await controller.returnClipboard()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc func showWindow(_ sender: Any?) { self.window?.show() }

    private static var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// While the window is open Talkspun is a normal app with a Dock icon. Without it only the menu bar item stays.
final class MainWindow: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        NSApp.setActivationPolicy(.regular)
        let window = self.window ?? self.make()
        self.window = window
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = Brand.name
        window.contentViewController = RootHost.make(self.model)
        window.setContentSize(NSSize(width: 980, height: 680))
        window.contentMinSize = RootView.minimumSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Main")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // The views, their layers and their caches go with the window.
        self.window?.delegate = nil
        self.window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

/// The overlay stays a moment after the text has arrived, longer when there is something to read.
final class OverlayTimer {
    private let model: AppModel
    private let overlay: RecordingOverlay
    private var hiding: Task<Void, Never>?
    private var wasActive = false

    init(model: AppModel) {
        self.model = model
        self.overlay = RecordingOverlay(model: model)
        track { [weak self] in self?.follow(model.phase) }
    }

    private func follow(_ phase: Phase) {
        if phase.isActive {
            self.hiding?.cancel()
            self.wasActive = true
            // The window shows the same thing larger.
            if !NSApp.isActive { self.overlay.show() }
            return
        }
        var failed = false
        if case .failed = phase { failed = true }
        guard self.wasActive || failed else { return }
        self.wasActive = false
        if failed, !NSApp.isActive { self.overlay.show() }
        let hasMessage = failed || self.model.notice != nil
        self.hiding = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(hasMessage ? 5 : 1.6))) != nil else { return }
            self?.overlay.hide()
        }
    }
}
