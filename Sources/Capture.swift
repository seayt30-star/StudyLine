import AppKit
import ScreenCaptureKit
import SwiftUI
import Vision

/// ⌥⌃3: reads the text in the window you're looking at, whatever it is: a Google Doc, a website,
/// a PDF, a Word file or any other app. It takes a picture of that one window and reads the
/// text with Apple's on-device text recognition. The picture is never saved or sent anywhere.
enum ScreenCapture {
    enum CaptureError: LocalizedError {
        case noPermission, noWindow, noText, needsNewerMac

        var errorDescription: String? {
            switch self {
            case .noPermission:
                return "Study Helper needs permission to see your screen. Turn on Study Helper in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen Study Helper."
            case .noWindow:
                return "Click the window you want to study first, then press ⌥⌃3."
            case .noText:
                return "Study Helper couldn't find any text in that window."
            case .needsNewerMac:
                return "Reading the screen needs macOS 14 or later. Copy the text instead (⌘A, ⌘C) and press ⌥⌃3."
            }
        }
    }

    /// The window that was in front when ⌥⌃3 was pressed.
    struct FrontWindow {
        let windowID: CGWindowID
        let title: String
        let appName: String
        let bundleID: String
    }

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows macOS's permission prompt (only the first time).
    static func requestPermission() { CGRequestScreenCaptureAccess() }

    static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Finds the front window of the app you're using (never Study Helper's own windows).
    static func frontWindow() -> FrontWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        // The list goes from the front window to the back.
        for info in windows {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            if let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
               (bounds["Width"] ?? 0) < 200 || (bounds["Height"] ?? 0) < 150 { continue }
            return FrontWindow(windowID: id,
                               title: (info[kCGWindowName as String] as? String ?? "").cleanedName(limit: 120),
                               appName: app.localizedName ?? "App",
                               bundleID: app.bundleIdentifier ?? "")
        }
        return nil
    }

    /// Takes a picture of one window and returns the text in it.
    @available(macOS 14.0, *)
    static func text(in window: FrontWindow) async throws -> String {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scWindow = content.windows.first(where: { $0.windowID == window.windowID }) else {
            throw CaptureError.noWindow
        }
        let config = SCStreamConfiguration()
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        config.width = Int(scWindow.frame.width * scale)
        config.height = Int(scWindow.frame.height * scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: scWindow),
            configuration: config)
        let text = try await recognizeText(in: image)
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 else { throw CaptureError.noText }
        return text
    }

    /// Apple's on-device text recognition (nothing leaves the Mac).
    static func recognizeText(in image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

/// A small message in the top-right corner that fades away, so ⌥⌃3 doesn't interrupt you.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(_ message: String, isError: Bool = false, seconds: Double = 4) {
        let view = HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "graduationcap.fill")
                .foregroundColor(isError ? .orange : .accentColor)
            Text(message).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(.regularMaterial)
        .cornerRadius(10)

        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .transient]
            return p
        }()
        self.panel = panel
        panel.contentView = hosting
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrame(NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 10,
                                  width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()

        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}
