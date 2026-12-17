// Stat Bar: live player stats and game clocks in the macOS menu bar (macOS 13+).
// Click the + to see every player you follow; the top bar shows one of them live.

import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let tracker = Tracker()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var manageWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Stat Bar")?
                .withSymbolConfiguration(config)
            button.imagePosition = .imageLeading
            button.action = #selector(togglePanel)
            button.target = self
        }

        popover.behavior = .transient // closes when you click somewhere else
        popover.animates = true
        let panel = NSHostingController(rootView: PanelView(
            tracker: tracker,
            openManage: { [weak self] in self?.openManage() },
            quit: { NSApp.terminate(nil) }))
        panel.sizingOptions = .preferredContentSize // the panel grows and shrinks with its contents
        popover.contentViewController = panel

        tracker.onUpdate = { [weak self] in self?.updateTitle() }
        tracker.start()
        updateTitle()

        if tracker.players.isEmpty { openManage() }
    }

    /// The text next to the + : the featured player's live stats.
    private func updateTitle() {
        guard let button = statusItem.button else { return }
        var title = ""
        if let player = tracker.featured, let status = tracker.status[player.id] {
            let name = player.shortName.split(separator: " ").last.map(String.init) ?? player.shortName
            switch status.state {
            case .live: title = "\(name) \(status.shortStats) · \(status.clock)"
            case .final: title = "\(name) \(status.shortStats) · Final"
            case .upcoming: title = "\(name) · \(status.clock)"
            case .noGame: title = ""
            }
        }
        button.attributedTitle = NSAttributedString(
            string: title.isEmpty ? "" : " " + title,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            tracker.refreshNow()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func openManage() {
        popover.performClose(nil)
        if manageWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ManageView(tracker: tracker)))
            window.title = "Stat Bar: Players"
            window.isReleasedWhenClosed = false
            window.center()
            manageWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        manageWindow?.makeKeyAndOrderFront(nil)
    }

    // Opening the app again shows the player list.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openManage()
        return true
    }

    // Menu bar apps have no visible menu, so add a hidden Edit menu to make ⌘C/⌘V/⌘A work in the search box.
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}

@main
@MainActor
struct StatBarMain {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        app.run()
    }
}
