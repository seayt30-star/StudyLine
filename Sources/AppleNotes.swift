import AppKit

/// Saves topics and study guides in the Mac's Notes app, in a "Study Helper" folder:
/// one note per topic, plus one "… – Study Guide" note per guide. Call it from the main thread.
enum AppleNotes {
    static let folder = "Study Helper"

    struct ScriptError: LocalizedError {
        let message: String
        var errorDescription: String? {
            "Couldn't save to the Notes app: \(message) If macOS asked about controlling Notes, choose Allow (System Settings → Privacy & Security → Automation)."
        }
    }

    static func guideNoteName(for topic: String) -> String { "\(topic) – Study Guide" }

    /// Adds a section (title, date, source link, notes) to the end of the topic's note.
    static func addSection(topic: String, title: String, link: String?, notes: String) throws {
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
        var html = "<div><br></div><h2>\(escape(title))</h2><div><i>\(escape(date))</i>"
        if let link, let safe = safeLink(link) {
            html += " · <a href=\"\(escape(safe))\">\(escape(safe))</a>"
        }
        html += "</div>" + markdownToHTML(notes)

        let note = quoted(topic)
        try run("""
        tell application "Notes"
            tell default account
                if not (exists folder \(quoted(folder))) then make new folder with properties {name:\(quoted(folder))}
                tell folder \(quoted(folder))
                    if exists note \(note) then
                        set body of note \(note) to (body of note \(note)) & \(quoted(html))
                    else
                        make new note with properties {name:\(note), body:\(quoted("<h1>\(escape(topic))</h1>" + html))}
                    end if
                end tell
            end tell
        end tell
        """)
    }

    /// Creates or replaces a whole note (used for study guides).
    static func replaceNote(named name: String, markdown: String) throws {
        let html = "<h1>\(escape(name))</h1>" + markdownToHTML(markdown)
        let note = quoted(name)
        try run("""
        tell application "Notes"
            tell default account
                if not (exists folder \(quoted(folder))) then make new folder with properties {name:\(quoted(folder))}
                tell folder \(quoted(folder))
                    if exists note \(note) then
                        set body of note \(note) to \(quoted(html))
                    else
                        make new note with properties {name:\(note), body:\(quoted(html))}
                    end if
                end tell
            end tell
        end tell
        """)
    }

    /// Opens the Notes app at the given note.
    static func open(noteNamed name: String) throws {
        try run("""
        tell application "Notes"
            activate
            try
                show note \(quoted(name)) of folder \(quoted(folder)) of default account
            end try
        end tell
        """)
    }

    private static func run(_ source: String) throws {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            throw ScriptError(message: error[NSAppleScript.errorMessage] as? String ?? "unknown error.")
        }
    }

    /// Makes any text a safe AppleScript string literal, so names and page text
    /// can never break out of the quotes and run as script.
    static func quoted(_ text: String) -> String {
        let cleaned = String(text.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0)
        })
        let escaped = cleaned
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// Only plain web links are allowed in notes (no javascript: or file: links).
    static func safeLink(_ link: String) -> String? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url.absoluteString
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func inline(_ text: String) -> String {
        escape(text).replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
    }

    /// Turns the AI's simple Markdown (headings, bullets, **bold**) into HTML for Notes.
    static func markdownToHTML(_ markdown: String) -> String {
        markdown.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return "" }
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                return "<h3>\(inline(heading))</h3>"
            }
            for bullet in ["- ", "* ", "• "] where trimmed.hasPrefix(bullet) {
                let level = line.prefix { $0 == " " || $0 == "\t" }.count / 2
                let pad = String(repeating: "&nbsp;&nbsp;&nbsp;&nbsp;", count: level)
                return "<div>\(pad)• \(inline(String(trimmed.dropFirst(bullet.count))))</div>"
            }
            return "<div>\(inline(trimmed))</div>"
        }.joined()
    }
}
