// Study Helper: a menu bar study buddy for macOS 13+.
//
//   ⌥⌃1  Explain: copy a question (⌘C), then press. Explains the idea, gives hints and
//        checks your reasoning, but never gives away the answer.
//   ⌥⌃2  Practice quiz from your notes or one of your topics.
//   ⌥⌃3  Capture: reads whatever you're looking at (Google Docs, websites, PDFs, any app),
//        makes notes and saves them to the right topic automatically. Open a topic and
//        click "Create Study Guide" for a guide, memory tricks and flashcards.
//   ⌥⌃0  Hide or show the menu bar icon (shortcuts keep working while it's hidden).

import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Global shortcuts (Carbon hot keys: no extra permissions needed)

private func hotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?,
                           _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKey = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
    let id = hotKey.id
    Task { @MainActor in HotKeys.fire(id) }
    return noErr
}

@MainActor
final class HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
    }

    /// Registers Option + Control + the given key.
    func register(id: UInt32, keyCode: Int, action: @escaping () -> Void) {
        HotKeys.actions[id] = action
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5354_4850), id: id) // "STHP"
        RegisterEventHotKey(UInt32(keyCode), UInt32(optionKey | controlKey), hotKeyID,
                            GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }

    static func fire(_ id: UInt32) { actions[id]?() }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKeys: HotKeys!
    private let store = TopicStore()
    private let account = AccountManager()
    private lazy var explainModel = ExplainModel(store: store)
    private let quizModel = QuizModel()
    private var explainWindow: NSWindow?
    private var quizWindow: NSWindow?
    private var topicsWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var toggleIconItem: NSMenuItem!
    /// ⌥⌃3's work in progress, so it can be stopped.
    private var captureTask: Task<Void, Never>?

    private var iconHidden: Bool {
        get { UserDefaults.standard.bool(forKey: "iconHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "iconHidden") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()

        account.store = store
        store.onChange = { [weak self] data in self?.account.scheduleUpload(data) }
        explainModel.showTopics = { [weak self] in self?.openTopics() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "graduationcap",
                                           accessibilityDescription: "Study Helper")
        statusItem.menu = buildMenu()
        statusItem.isVisible = !iconHidden

        hotKeys = HotKeys()
        hotKeys.register(id: 1, keyCode: kVK_ANSI_1) { [weak self] in self?.openExplain() }
        hotKeys.register(id: 2, keyCode: kVK_ANSI_2) { [weak self] in self?.openQuiz() }
        hotKeys.register(id: 3, keyCode: kVK_ANSI_3) { [weak self] in self?.captureScreen() }
        hotKeys.register(id: 4, keyCode: kVK_ANSI_0) { [weak self] in self?.toggleIcon() }

        // Open Settings at the start until the AI and screen reading are set up.
        if (!AI.onDevice && Keychain.get(AI.claudeKeyName) == nil) || !ScreenCapture.hasPermission {
            openSettings()
        } else {
            Toast.show("Study Helper is on. It's the 🎓 in the top bar. Press ⌥⌃3 on anything you're studying to save it.",
                       seconds: 6)
        }
        Task { await account.sync() }
    }

    // Opening the app again (from Applications or Spotlight) brings a hidden icon back.
    // It also opens My Topics, so you can see it's running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setIconHidden(false)
        openTopics()
        return true
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            menu.addItem(item)
            return item
        }
        _ = add("Explain Copied Question", #selector(openExplain), "1", [.option, .control])
        _ = add("Practice Quiz…", #selector(openQuiz), "2", [.option, .control])
        _ = add("Save What's on Screen", #selector(captureScreen), "3", [.option, .control])
        _ = add("Stop Making Notes", #selector(stopWorking), "", [])
        _ = add("Add Copied Text to a Topic…", #selector(sortCopiedPage), "", [])
        _ = add("My Topics & Study Guides", #selector(openTopics), "", [])
        menu.addItem(.separator())
        toggleIconItem = add(iconHidden ? "Show Menu Bar Icon" : "Hide Menu Bar Icon",
                             #selector(toggleIcon), "0", [.option, .control])
        _ = add("Settings & Account…", #selector(openSettings), ",", [.command])
        menu.addItem(.separator())
        _ = add("Quit Study Helper", #selector(quit), "q", [.command])
        return menu
    }

    // Menu bar apps have no visible menu, so add a hidden Edit menu to make ⌘C/⌘V/⌘A work in text boxes.
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    private func show<V: View>(_ window: inout NSWindow?, title: String, view: V) {
        if window == nil {
            let newWindow = NSWindow(contentViewController: NSHostingController(rootView: view))
            newWindow.title = title
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func openExplain() {
        explainModel.load(from: NSPasteboard.general.string(forType: .string))
        show(&explainWindow, title: "Study Helper: Explain",
             view: ExplainView(model: explainModel, store: store))
    }

    @objc func openQuiz() {
        show(&quizWindow, title: "Study Helper: Practice Quiz", view: QuizView(model: quizModel, store: store))
    }

    @objc func openTopics() {
        show(&topicsWindow, title: "Study Helper: My Topics", view: TopicsView(store: store))
    }

    @objc func openSettings() {
        show(&settingsWindow, title: "Study Helper: Settings & Account", view: SettingsView(account: account))
    }

    /// ⌥⌃3: reads the front window, makes notes and saves them to a topic, without opening anything.
    @objc func captureScreen() {
        if captureTask != nil {
            Toast.show("Still making notes on the last page. Wait for it to finish, or stop it.",
                       seconds: 6, onStop: { [weak self] in self?.stopWorking() })
            return
        }
        // Read these before anything else, while the window you're studying is still in front.
        let window = ScreenCapture.frontWindow()
        let page = window.flatMap { frontBrowserPage(bundleID: $0.bundleID) }
        let stop: () -> Void = { [weak self] in self?.stopWorking() }

        captureTask = Task {
            defer { captureTask = nil }
            do {
                guard #available(macOS 14.0, *) else { throw ScreenCapture.CaptureError.needsNewerMac }
                guard let window else { throw ScreenCapture.CaptureError.noWindow }
                let title = page?.title ?? (window.title.isEmpty ? window.appName : window.title)
                Toast.show("Reading “\(title)”…", seconds: 60, onStop: stop)
                let text = try await ScreenCapture.text(in: window)
                let source = window.title.isEmpty ? window.appName : "\(window.appName) – \(window.title)"
                try Task.checkCancellation()
                Toast.show("Making notes on “\(title)”…", seconds: 300, onStop: stop)
                let message = try await store.autoSave(title: title, url: page?.url, source: source, text: text)
                Toast.show(message + "\nScrolled down? Press ⌥⌃3 again to add more.", seconds: 8)
            } catch is CancellationError {
                Toast.show("Stopped. Nothing was saved.", seconds: 4)
            } catch let error as ScreenCapture.CaptureError where error == .noPermission {
                ScreenCapture.requestPermission()
                Toast.show(error.localizedDescription, isError: true, seconds: 20)
                ScreenCapture.openPermissionSettings()
            } catch let error as ScreenCapture.CaptureError where error == .needsNewerMac {
                // Older Macs: use what was copied instead.
                sortCopiedPage()
            } catch {
                NSSound.beep()
                Toast.show("Couldn't save that: \(error.localizedDescription)", isError: true, seconds: 12)
            }
        }
    }

    /// Stops ⌥⌃3 notes or a study guide that's being made. Nothing half-done is saved.
    @objc func stopWorking() {
        captureTask?.cancel()
        store.stopWorking()
    }

    /// Takes copied text and lets you choose its topic.
    @objc func sortCopiedPage() {
        // Read before Study Helper comes to the front.
        let page = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.flatMap { frontBrowserPage(bundleID: $0) }
        let copied = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        openTopics()
        guard !copied.isEmpty else {
            store.report("Nothing copied yet. Copy the text first (⌘A, then ⌘C).", isError: true)
            return
        }
        store.receive(title: page?.title ?? "Copied text", url: page?.url, text: copied)
    }

    /// Title and link of the front browser tab. macOS asks once for permission ("Automation");
    /// if the answer is no, pages are saved without a link.
    private func frontBrowserPage(bundleID id: String) -> (title: String, url: String)? {
        // Only these fixed scripts ever run; nothing from the page is put into them.
        let script: String
        switch id {
        case "com.apple.Safari":
            script = #"tell application id "com.apple.Safari" to return (name of current tab of front window) & linefeed & (URL of current tab of front window)"#
        case "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser":
            script = "tell application id \"\(id)\" to return (title of active tab of front window) & linefeed & (URL of active tab of front window)"
        default:
            return nil
        }
        var error: NSDictionary?
        guard let result = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue else { return nil }
        let parts = result.components(separatedBy: "\n")
        guard parts.count >= 2 else { return nil }
        return (parts[0].cleanedName(limit: 120), parts[1])
    }

    @objc func toggleIcon() { setIconHidden(!iconHidden) }

    private func setIconHidden(_ hidden: Bool) {
        iconHidden = hidden
        statusItem.isVisible = !hidden
        toggleIconItem.title = hidden ? "Show Menu Bar Icon" : "Hide Menu Bar Icon"
    }

    @objc func quit() { NSApp.terminate(nil) }
}

@main
@MainActor
struct StudyHelperMain {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        app.run()
    }
}
