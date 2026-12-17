// Stat Bar: live player stats and game clocks in the macOS menu bar (macOS 13+).
// Click the + to see every player you follow; the top bar shows one of them live.

import AppKit
import ServiceManagement
import SwiftUI

/// "Open at Login", using macOS's own login items list.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns a message if it didn't work.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "Couldn't change this here. Add Stat Bar in System Settings → General → Login Items instead."
        }
    }
}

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
            statusItem.behavior = [] // can't be dragged off the menu bar by accident
            button.action = #selector(clicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp]) // right-click shows a quick menu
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

        // First time: open at login, so the stats keep updating after you restart your Mac.
        if !UserDefaults.standard.bool(forKey: "askedLogin") {
            UserDefaults.standard.set(true, forKey: "askedLogin")
            _ = LoginItem.set(true)
        }
    }

    /// The text next to the + : the featured player's live stats. Kept short, because macOS
    /// hides menu bar icons completely when there isn't room for them (next to the notch).
    private func updateTitle() {
        guard let button = statusItem.button else { return }
        var title = ""
        if let player = tracker.featured, let status = tracker.status[player.id] {
            let name = player.shortName.split(separator: " ").last.map(String.init) ?? player.shortName
            switch status.state {
            case .live: title = "\(name) \(Self.compact(status.shortStats)) \(Self.compactClock(status.clock))"
            case .final: title = "\(name) \(Self.compact(status.shortStats)) F"
            case .upcoming: title = "\(name) \(Self.timeOnly(status.clock))"
            case .noGame: title = ""
            }
        }
        if !tracker.showStatsInBar { title = "" }
        if title.count > 26 { title = String(title.prefix(25)) + "…" }
        button.attributedTitle = NSAttributedString(
            string: title.isEmpty ? "" : " " + title,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        statusItem.isVisible = true
    }

    /// "24 PTS · 8 REB · 6 AST" → "24p 8r 6a"
    private static func compact(_ stats: String) -> String {
        let short = ["PTS": "p", "REB": "r", "AST": "a", "3PT": "×3", "STL": "s", "BLK": "b",
                     "YDS": "yd", "TD": "td", "REC": "rec", "CAR": "car", "INT": "int",
                     "G": "g", "A": "a", "S": "sog", "SV": "sv", "HR": "hr", "RBI": "rbi", "K": "k"]
        return stats.components(separatedBy: " | ").first?
            .components(separatedBy: " · ").map { piece -> String in
                guard let space = piece.lastIndex(of: " ") else { return piece }
                let label = String(piece[piece.index(after: space)...])
                return String(piece[..<space]) + (short[label] ?? " " + label)
            }
            .joined(separator: " ") ?? stats
    }

    /// "4:32 - 3rd" → "4:32 Q3"-style short clock; anything else is kept short.
    private static func compactClock(_ clock: String) -> String {
        let parts = clock.components(separatedBy: " - ")
        guard parts.count == 2 else { return String(clock.prefix(10)) }
        let period = parts[1].replacingOccurrences(of: " Quarter", with: "")
            .replacingOccurrences(of: " Period", with: "")
        return "\(parts[0]) \(period)"
    }

    /// "12/17 - 7:30 PM EST" → "7:30 PM"
    private static func timeOnly(_ clock: String) -> String {
        let parts = clock.components(separatedBy: " - ")
        let time = parts.count == 2 ? parts[1] : clock
        return time.replacingOccurrences(of: #" [A-Z]{2,4}$"#, with: "", options: .regularExpression)
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showQuickMenu()
        } else {
            togglePanel()
        }
    }

    /// Right-click on the +: the basics, in case you just want to refresh or quit.
    private func showQuickMenu() {
        popover.performClose(nil)
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh Now", action: #selector(refreshFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Players…", action: #selector(openManageFromMenu), keyEquivalent: "").target = self
        let stats = menu.addItem(withTitle: "Show Stats Next to +", action: #selector(toggleStatsInBar), keyEquivalent: "")
        stats.target = self
        stats.state = tracker.showStatsInBar ? .on : .off
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isOn ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Stat Bar", action: #selector(quitApp), keyEquivalent: "q").target = self
        // Show the menu under the +, then go back to opening the panel on a normal click.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func refreshFromMenu() { tracker.refreshNow() }
    @objc private func openManageFromMenu() { openManage() }
    @objc private func toggleStatsInBar() { tracker.showStatsInBar.toggle() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        if let problem = LoginItem.set(!LoginItem.isOn) {
            let alert = NSAlert()
            alert.messageText = "Open at Login"
            alert.informativeText = problem
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func togglePanel() {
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
