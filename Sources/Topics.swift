import AppKit

// MARK: - Data

struct TopicItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String?
    var date = Date()
    var notes: String
    /// Where it came from when it isn't a web page, like "Preview – Chapter 3.pdf".
    var source: String?
    /// The text that was read from the screen or copied (kept so study guides can use it).
    var originalText: String?

    /// What identifies "the same page or file" when it's captured again.
    var sourceKey: String { (url ?? source ?? title).lowercased() }
}

struct Flashcard: Codable, Identifiable, Hashable {
    var id = UUID()
    var front: String
    var back: String
}

struct Topic: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var items: [TopicItem] = []
    var guide: String?
    var cards: [Flashcard] = []
    var updatedAt = Date()
}

/// Everything a person has saved. Stored on this Mac, and in their account if they sign in.
struct StudyData: Codable, Equatable {
    var topics: [Topic] = []
    /// Ids of deleted topics and pages, so a deletion on one Mac isn't undone by another.
    var deleted: [UUID] = []

    /// Combines two copies (this Mac's and the account's) without losing anything.
    static func merge(_ a: StudyData, _ b: StudyData) -> StudyData {
        let deleted = Set(a.deleted).union(b.deleted)
        var byName: [String: Topic] = [:]
        var order: [String] = []
        for topic in a.topics + b.topics where !deleted.contains(topic.id) {
            let key = topic.name.lowercased()
            guard let existing = byName[key] else {
                var copy = topic
                copy.items.removeAll { deleted.contains($0.id) }
                byName[key] = copy
                order.append(key)
                continue
            }
            var merged = topic.updatedAt > existing.updatedAt ? topic : existing
            var items: [UUID: TopicItem] = [:]
            for item in existing.items + topic.items where !deleted.contains(item.id) { items[item.id] = item }
            merged.items = items.values.sorted { $0.date < $1.date }
            byName[key] = merged
        }
        let topics = order.compactMap { byName[$0] }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return StudyData(topics: topics, deleted: deleted.sorted { $0.uuidString < $1.uuidString })
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// Something waiting to be sorted into a topic.
struct PendingPage {
    var title: String
    var url: String?
    var text: String
}

// MARK: - Store

@MainActor
final class TopicStore: ObservableObject {
    @Published private(set) var data = StudyData()
    @Published var pending: PendingPage?
    @Published var suggestion = ""
    @Published var suggesting = false
    @Published var working = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published var selectedTopicID: UUID?
    /// When on, every explanation is saved to the topic the AI picks, without asking.
    @Published var autoSaveExplanations: Bool {
        didSet { UserDefaults.standard.set(autoSaveExplanations, forKey: "autoSaveExplanations") }
    }

    /// Called after every change, so the account can upload it.
    var onChange: ((StudyData) -> Void)?

    var topics: [Topic] { data.topics }
    var selectedTopic: Topic? { data.topics.first { $0.id == selectedTopicID } }

    static let fileURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Study Helper", isDirectory: true)
        .appendingPathComponent("topics.json")

    init() {
        autoSaveExplanations = UserDefaults.standard.bool(forKey: "autoSaveExplanations")
        load()
    }

    // MARK: Saving on this Mac

    private func load() {
        guard let raw = try? Data(contentsOf: Self.fileURL),
              let decoded = try? StudyData.decoder.decode(StudyData.self, from: raw) else { return }
        data = decoded
    }

    private func save() {
        do {
            let folder = Self.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try StudyData.encoder.encode(data).write(to: Self.fileURL, options: .atomic)
            // Only this Mac user can read the file.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.fileURL.path)
        } catch {
            report("Couldn't save: \(error.localizedDescription)", isError: true)
        }
        onChange?(data)
    }

    /// Replaces everything with a merged copy from the account.
    func replaceAll(with merged: StudyData) {
        guard merged != data else { return }
        data = merged
        save()
    }

    func report(_ message: String?, isError: Bool = false) {
        status = message
        statusIsError = isError
    }

    // MARK: Sorting a page into a topic

    /// Starts sorting: shows the page and asks the AI which topic it belongs in.
    func receive(title: String, url: String?, text: String, autoSave: Bool = false) {
        let page = PendingPage(title: title.cleanedName(limit: 120), url: url,
                               text: String(text.prefix(AppConfig.maxInputCharacters)))
        pending = page
        suggestion = ""
        suggesting = true
        report(text.count > AppConfig.maxInputCharacters
               ? "This page is very long, so only the first \(AppConfig.maxInputCharacters) characters are used." : nil)
        Task {
            let names = data.topics.map(\.name)
            let sample = String(page.text.prefix(3000))
            let answer = (try? await AI.ask(system: Prompts.topicPicker(existing: names),
                                            user: "<material>\nTitle: \(page.title)\n\n\(sample)\n</material>"))
            suggestion = Self.cleanTopicName(answer ?? "", existing: names)
            suggesting = false
            if autoSave { savePending() }
        }
    }

    func cancelPending() {
        pending = nil
        report(nil)
    }

    /// Makes notes from the pending page and saves them in the chosen topic.
    func savePending() {
        guard let page = pending else { return }
        let name = Self.cleanTopicName(suggestion, existing: data.topics.map(\.name))
        working = true
        report("Making notes for “\(name)”…")
        workTask = Task {
            do {
                let parts = page.text.chunks(of: AI.chunkSize)
                var notes: [String] = []
                for (index, part) in parts.enumerated() {
                    try Task.checkCancellation()
                    if parts.count > 1 { report("Making notes… (part \(index + 1) of \(parts.count))") }
                    let text = try await AI.ask(system: Prompts.noteTaker, user: "<material>\n\(part)\n</material>")
                    notes.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                try Task.checkCancellation()
                let item = TopicItem(title: page.title.isEmpty ? "Notes" : page.title,
                                     url: page.url.flatMap(AppleNotes.safeLink),
                                     notes: notes.joined(separator: "\n"))
                let topicID = add(item, toTopicNamed: name)
                pending = nil
                selectedTopicID = topicID
                do {
                    try AppleNotes.addSection(topic: name, title: item.title, link: item.url, notes: item.notes)
                    report("Saved to “\(name)” (also in the Notes app).")
                } catch {
                    report("Saved to “\(name)” in Study Helper. \(error.localizedDescription)", isError: true)
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report("Stopped. Nothing was saved.")
                } else {
                    report(error.localizedDescription, isError: true)
                }
            }
            working = false
            workTask = nil
        }
    }

    /// Notes or a study guide being made right now (so the Stop button can cancel it).
    private var workTask: Task<Void, Never>?

    /// The Stop button: cancels the notes or study guide being made.
    func stopWorking() {
        workTask?.cancel()
    }

    @discardableResult
    private func add(_ item: TopicItem, toTopicNamed name: String) -> UUID {
        if let index = data.topics.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            data.topics[index].items.append(item)
            data.topics[index].updatedAt = Date()
            save()
            return data.topics[index].id
        }
        let topic = Topic(name: name, items: [item])
        data.topics.append(topic)
        data.topics.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        return topic.id
    }

    static func cleanTopicName(_ raw: String, existing: [String]) -> String {
        var name = raw.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        name = name.replacingOccurrences(of: #"^(topic|name)\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”*-.#"))
        name = name.cleanedName(limit: 40)
        if name.isEmpty { return "General" }
        // Use the existing spelling if it matches a topic the student already has.
        return existing.first { $0.lowercased() == name.lowercased() } ?? name
    }

    // MARK: Saving automatically (⌥⌃3)

    /// Makes notes from captured text and saves them without asking. If the same page or file
    /// was saved before, the new notes are added to it; otherwise the AI picks the topic.
    /// Returns a short message saying where it went.
    func autoSave(title: String, url: String?, source: String?, text: String) async throws -> String {
        let text = String(text.prefix(AppConfig.maxInputCharacters))
        let url = url.flatMap(AppleNotes.safeLink)
        let key = (url ?? source ?? title).lowercased()

        // Make notes with the AI. If the AI can't right now, still save the page (with its text)
        // so nothing is lost; notes and the topic can be sorted out later.
        let newNotes: String
        var aiProblem: String?
        do {
            var notes: [String] = []
            for part in text.chunks(of: AI.chunkSize) {
                try Task.checkCancellation()
                notes.append(try await AI.ask(system: Prompts.noteTaker, user: "<material>\n\(part)\n</material>")
                    .trimmingCharacters(in: .whitespacesAndNewlines))
            }
            newNotes = notes.joined(separator: "\n")
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            aiProblem = error.localizedDescription
            newNotes = String(text.prefix(3000))
        }
        try Task.checkCancellation()
        let warning = aiProblem.map { "\nNo AI notes this time (\($0)), so the page's text was saved instead." } ?? ""
        let keptText = String(text.prefix(20_000))

        // Same page or file as before: add to it.
        for t in data.topics.indices {
            if let i = data.topics[t].items.firstIndex(where: { $0.sourceKey == key }) {
                data.topics[t].items[i].notes += "\n" + newNotes
                let earlier = data.topics[t].items[i].originalText ?? ""
                data.topics[t].items[i].originalText = String((earlier + "\n\n" + keptText).suffix(20_000))
                data.topics[t].items[i].date = Date()
                data.topics[t].updatedAt = Date()
                let name = data.topics[t].name
                save()
                try? AppleNotes.addSection(topic: name, title: title, link: url, notes: newNotes)
                return "Added more to “\(title)” in \(name)." + warning
            }
        }

        let names = data.topics.map(\.name)
        var answer: String? = "Unsorted"
        if aiProblem == nil {
            answer = try? await AI.ask(system: Prompts.topicPicker(existing: names),
                                       user: "<material>\nTitle: \(title)\n\n\(text.prefix(3000))\n</material>")
        }
        try Task.checkCancellation()
        let name = Self.cleanTopicName(answer ?? "", existing: names)
        let item = TopicItem(title: title.isEmpty ? "Notes" : title, url: url, notes: newNotes,
                             source: url == nil ? source : nil, originalText: keptText)
        selectedTopicID = add(item, toTopicNamed: name)
        try? AppleNotes.addSection(topic: name, title: item.title, link: url, notes: newNotes)
        return "Saved “\(item.title)” to \(name)." + warning
    }

    /// Moves a saved page to another topic (or a new one).
    func moveItem(_ itemID: UUID, from topicID: UUID, toTopicNamed rawName: String) {
        guard let from = data.topics.firstIndex(where: { $0.id == topicID }),
              let i = data.topics[from].items.firstIndex(where: { $0.id == itemID }) else { return }
        let name = Self.cleanTopicName(rawName, existing: data.topics.map(\.name))
        guard name.lowercased() != data.topics[from].name.lowercased() else { return }
        let item = data.topics[from].items.remove(at: i)
        data.topics[from].updatedAt = Date()
        selectedTopicID = add(item, toTopicNamed: name)
        report("Moved “\(item.title)” to \(name).")
    }

    // MARK: Study guides

    func createStudyGuide(for topicID: UUID) {
        guard let topic = data.topics.first(where: { $0.id == topicID }), !topic.items.isEmpty else { return }
        working = true
        report("Writing your study guide…")
        workTask = Task {
            do {
                let material = topic.items.map { "\($0.title)\n\($0.notes)" }.joined(separator: "\n\n")
                let parts = material.chunks(of: AI.chunkSize)
                var guides: [String] = []
                var cards: [Flashcard] = []
                for (index, part) in parts.enumerated() {
                    try Task.checkCancellation()
                    if parts.count > 1 { report("Writing your study guide… (part \(index + 1) of \(parts.count))") }
                    let prompt = "Topic: \(topic.name)\n\n<notes>\n\(part)\n</notes>"
                    guides.append(try await AI.ask(system: Prompts.studyGuide, user: prompt, effort: "medium")
                        .trimmingCharacters(in: .whitespacesAndNewlines))
                    cards += Self.parseCards(try await AI.ask(system: Prompts.flashcards, user: prompt))
                }
                try Task.checkCancellation()
                guard let index = data.topics.firstIndex(where: { $0.id == topicID }) else {
                    working = false
                    workTask = nil
                    return
                }
                let guide = guides.joined(separator: "\n\n")
                data.topics[index].guide = guide
                data.topics[index].cards = cards
                data.topics[index].updatedAt = Date()
                save()
                do {
                    try AppleNotes.replaceGuide(topic: topic.name, markdown: guide)
                    report("Study guide ready, with \(cards.count) flashcards (also in the Notes app).")
                } catch {
                    report("Study guide ready. \(error.localizedDescription)", isError: true)
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report("Stopped. Your study guide wasn't changed.")
                } else {
                    report(error.localizedDescription, isError: true)
                }
            }
            working = false
            workTask = nil
        }
    }

    /// Reads "front :: back" lines.
    static func parseCards(_ text: String) -> [Flashcard] {
        text.components(separatedBy: "\n").compactMap { line in
            let cleaned = line.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^([-*•]|\d+[.)])\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
            guard let range = cleaned.range(of: "::") else { return nil }
            let front = cleaned[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let back = cleaned[range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !front.isEmpty, !back.isEmpty else { return nil }
            return Flashcard(front: front, back: back)
        }
    }

    // MARK: Deleting

    func deleteItem(_ itemID: UUID, from topicID: UUID) {
        guard let index = data.topics.firstIndex(where: { $0.id == topicID }) else { return }
        data.topics[index].items.removeAll { $0.id == itemID }
        data.topics[index].updatedAt = Date()
        data.deleted.append(itemID)
        save()
    }

    func deleteTopic(_ topicID: UUID) {
        data.topics.removeAll { $0.id == topicID }
        data.deleted.append(topicID)
        if selectedTopicID == topicID { selectedTopicID = nil }
        save()
    }
}
