import AppKit
import Observation
import SegueKit
import SwiftUI

/// The icon in the menu bar, and what comes out of it.
///
/// In AppKit rather than a MenuBarExtra, which can't be closed from the
/// keyboard or say when it has been opened.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let opening = Opening()
    private var settings: NSWindow?
    private var roulette: NSWindow?
    private var model: Model? { try? Model.shared.get() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.delegate = self
        let hosting = NSHostingController(rootView: content)
        // Said before it's shown. Left to find out for itself, it opens too small and grows off the top of the screen.
        hosting.sizingOptions = []
        popover.contentViewController = hosting
        popover.contentSize = NSSize(width: 380, height: 560)
        showState()
        keepUpToDate()
        // Closing the lid shouldn't mean music when it's next opened.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep),
                                                          name: NSWorkspace.willSleepNotification, object: nil)
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["SEGUE_SHOW_SETTINGS"] != nil { openSettings() }
        if environment["SEGUE_SHOW_ROULETTE"] != nil { openRoulette() }
        if environment["SEGUE_SEARCH"] != nil || environment["SEGUE_SHOW_QUEUE"] != nil {
            // The icon isn't in its place yet.
            Task {
                try? await Task.sleep(for: .seconds(1))
                open()
            }
        }
        #endif
    }

    /// Opened again from the launcher, which otherwise has nothing to show for it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open()
        return false
    }

    /// The link that segue setup opens, for its music to be played here.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let source = urls.compactMap(Source.init(link:)).first, let model else { return }
        model.offered = source
        openSettings()
    }

    @ViewBuilder private var content: some View {
        switch Model.shared {
        case .success(let model):
            PopoverView(opening: opening, openSettings: { [weak self] in self?.openSettings() },
                        openRoulette: { [weak self] in self?.openRoulette() },
                        close: { [weak self] in self?.popover.performClose(nil) })
                .environment(model).environment(model.player).environment(model.scrobbler)
        case .failure(let error):
            ContentUnavailableView("No library", systemImage: "externaldrive.badge.xmark",
                                   description: Text(error.localizedDescription))
        }
    }

    // MARK: The icon

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            openMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            open()
        }
    }

    private func open() {
        guard let button = item.button, !popover.isShown else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidShow(_ notification: Notification) {
        opening.count += 1
        refresh()
    }

    /// Set only for as long as it's open, or a left click would open it too.
    private func openMenu() {
        popover.performClose(nil)
        let menu = NSMenu()
        if let player = model?.player {
            menu.autoenablesItems = false
            add(to: menu, player.isPlaying ? "Pause" : "Play", #selector(toggle)).isEnabled = player.current != nil || !player.queue.isEmpty
            add(to: menu, "Back", #selector(back)).isEnabled = player.canGoBack
            add(to: menu, "Skip", #selector(skip)).isEnabled = player.current != nil || !player.queue.isEmpty
            let random = add(to: menu, "Random Play", #selector(toggleRandom))
            random.state = player.isRandom ? .on : .off
            random.isEnabled = model?.installed != nil
            add(to: menu, "Cover Roulette", #selector(openRoulette)).isEnabled = model?.installed != nil
            menu.addItem(.separator())
        }
        add(to: menu, "Settings…", #selector(openSettings))
        add(to: menu, "Quit Segue", #selector(quit))
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// Whether it's playing, and what.
    private func showState() {
        withObservationTracking {
            let player = model?.player
            let track = player?.current?.track
            let isPlaying = player?.isPlaying == true
            item.button?.image = NSImage(systemSymbolName: isPlaying ? "music.quarternote.3" : "music.note",
                                         accessibilityDescription: isPlaying ? "Segue, playing" : "Segue")
            item.button?.toolTip = track.map { "\($0.title) - \($0.artist)" } ?? "Segue"
        } onChange: { [weak self] in
            // Told just before it changes, so look again once it has.
            Task { @MainActor in self?.showState() }
        }
    }

    @objc private func toggle() { model?.player.toggle() }
    @objc private func back() { model?.player.back() }
    @objc private func skip() { model?.player.skip() }
    @objc private func toggleRandom() { model.map { $0.player.playRandom(!$0.player.isRandom) } }
    @objc private func willSleep() { model?.player.pause() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: The library

    /// It may be left running for weeks, so opening it isn't enough to go by.
    private func keepUpToDate() {
        Task { [weak self] in
            while let self {
                self.refresh()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    private func refresh() {
        guard let model else { return }
        model.reachability.check()
        model.downloads.resume()
        model.scrobbler.send()
        Task { await model.update() }
    }

    // MARK: Settings

    @objc private func openSettings() {
        guard let model else { return }
        popover.performClose(nil)
        if settings == nil {
            let form = SettingsForm().formStyle(.grouped).frame(width: 460, height: 620).asksAboutOfferedSource()
                .environment(model).environment(model.player).environment(model.scrobbler)
            let window = NSWindow(contentViewController: NSHostingController(rootView: form))
            window.title = "Segue Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    // MARK: Cover roulette

    @objc private func openRoulette() {
        guard let model else { return }
        popover.performClose(nil)
        if roulette == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
            window.title = "Cover Roulette"
            window.contentMinSize = NSSize(width: 340, height: 340)
            window.collectionBehavior = .fullScreenPrimary
            window.isReleasedWhenClosed = false
            let wall = RouletteView { [weak window] in window?.occlusionState.contains(.visible) == true }
                .environment(model).environment(model.player).environment(model.scrobbler)
            let hosting = NSHostingView(rootView: wall)
            // The window says how big it is, not the covers.
            hosting.sizingOptions = []
            window.contentView = hosting
            window.center()
            window.setFrameAutosaveName("Cover Roulette")
            roulette = window
        }
        NSApp.activate()
        roulette?.makeKeyAndOrderFront(nil)
    }

    /// Never seen, but without one there is no pasting a key with ⌘V.
    private func mainMenu() -> NSMenu {
        let app = NSMenu()
        add(to: app, "Settings…", #selector(openSettings), key: ",")
        add(to: app, "Quit Segue", #selector(quit), key: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let bar = NSMenu()
        for menu in [app, edit, window] { bar.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        return bar
    }
}

/// Counts the times the popover has been opened, since its views don't come and go with it.
@MainActor
@Observable
final class Opening {
    var count = 0
}
