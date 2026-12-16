import AppKit

/// Saves to the Mac's Notes app, organized like this:
///   Study Helper (folder)
///     Cell Biology (folder, one per topic)
///       Cell Biology – Study Guide
///       Photosynthesis – Google Docs   (one note per page or file you saved)
/// Call it from the main thread.
enum AppleNotes {
    static let folder = "Study Helper"

    struct ScriptError: LocalizedError {
        let message: String
        var errorDescription: String? {
            "Couldn't save to the Notes app: \(message) If macOS asked about controlling Notes, choose Allow (System Settings → Privacy & Security → Automation)."
        }
    }

    static func guideNoteName(for topic: String) -> String { "\(topic) – Study Guide" }

    /// AppleScript that makes sure "Study Helper" → topic folder exists and puts it in `topicFolder`.
    private static func folderScript(topic: String) -> String {
        """
        if not (exists folder \(quoted(folder))) then make new folder with properties {name:\(quoted(folder))}
        set rootFolder to folder \(quoted(folder))
        if not (exists folder \(quoted(topic)) of rootFolder) then make new folder at rootFolder with properties {name:\(quoted(topic))}
        set topicFolder to folder \(quoted(topic)) of rootFolder
        """
    }

    /// Saves notes about one page or file as its own note in the topic's folder.
    /// Saving the same page again adds the new notes to the end of that note.
    static func addSection(topic: String, title: String, link: String?, notes: String) throws {
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
        var source = "<div><i>\(escape(date))</i>"
        if let link, let safe = safeLink(link) {
            source += " · <a href=\"\(escape(safe))\">Open the page</a>"
        }
        source += "</div><div><br></div>"
        let firstTime = "<h1>\(escape(title))</h1>" + source + markdownToHTML(notes)
        let more = "<div><br></div><h2>More, added \(escape(date))</h2>" + markdownToHTML(notes)

        let note = quoted(title)
        try run("""
        tell application "Notes"
            tell default account
                \(folderScript(topic: topic))
                if exists note \(note) of topicFolder then
                    set body of note \(note) of topicFolder to (body of note \(note) of topicFolder) & \(quoted(more))
                else
                    make new note at topicFolder with properties {name:\(note), body:\(quoted(firstTime))}
                end if
            end tell
        end tell
        """)
    }

    /// Creates or replaces the topic's study guide note.
    static func replaceGuide(topic: String, markdown: String) throws {
        let name = guideNoteName(for: topic)
        let html = "<h1>\(escape(name))</h1>" + markdownToHTML(markdown)
        let note = quoted(name)
        try run("""
        tell application "Notes"
            tell default account
                \(folderScript(topic: topic))
                if exists note \(note) of topicFolder then
                    set body of note \(note) of topicFolder to \(quoted(html))
                else
                    make new note at topicFolder with properties {name:\(note), body:\(quoted(html))}
                end if
            end tell
        end tell
        """)
    }

    /// Opens the Notes app at a note in the topic's folder (or the folder itself).
    static func open(topic: String, noteNamed name: String?) throws {
        try run("""
        tell application "Notes"
            activate
            try
                set topicFolder to folder \(quoted(topic)) of folder \(quoted(folder)) of default account
                try
                    show note \(quoted(name ?? "")) of topicFolder
                on error
                    show topicFolder
                end try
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

    /// Turns the AI's simple Markdown (headings, bullets, **bold**) into HTML for Notes,
    /// with real headings and bulleted lists.
    static func markdownToHTML(_ markdown: String) -> String {
        var html = ""
        var depth = 0 // how many lists are open
        func closeLists(to level: Int) {
            while depth > level { html += "</ul>"; depth -= 1 }
        }
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#") {
                closeLists(to: 0)
                let heading = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                html += "<div><br></div><h2>\(inline(heading))</h2>"
                continue
            }
            if let bullet = ["- ", "* ", "• "].first(where: { trimmed.hasPrefix($0) }) {
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                    .reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
                let level = min(indent / 2, depth) + 1 // at most one level deeper than before
                while depth < level { html += "<ul>"; depth += 1 }
                closeLists(to: level)
                html += "<li>\(inline(String(trimmed.dropFirst(bullet.count))))</li>"
                continue
            }
            closeLists(to: 0)
            html += "<div>\(inline(trimmed))</div>"
        }
        closeLists(to: 0)
        return html
    }
}
