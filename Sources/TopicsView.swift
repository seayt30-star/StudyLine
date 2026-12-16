import AppKit
import SwiftUI

/// Shows the AI's simple Markdown: "## headings", "- bullets" and **bold**.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            EmptyView()
        } else if trimmed.hasPrefix("#") {
            Text(Self.inline(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                .font(.headline)
                .padding(.top, 6)
        } else if let bullet = Self.bullet(trimmed) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                Text(Self.inline(bullet))
            }
            .padding(.leading, CGFloat(line.prefix { $0 == " " }.count / 2) * 14)
        } else {
            Text(Self.inline(trimmed))
        }
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) { return String(line.dropFirst(marker.count)) }
        return nil
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The "My Topics" window: sort pages into topics, read notes, make study guides, practice.
struct TopicsView: View {
    @ObservedObject var store: TopicStore
    @State private var practicing: Topic?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if store.pending != nil {
                        sortBox
                    }
                    if let status = store.status {
                        HStack {
                            if store.working { ProgressView().controlSize(.small) }
                            Text(status)
                                .foregroundColor(store.statusIsError ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if store.working {
                                Button("Stop") { store.stopWorking() }
                            }
                        }
                    }
                    if let topic = store.selectedTopic {
                        topicDetail(topic)
                    } else if store.pending == nil {
                        emptyState
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 760, minHeight: 560)
        .sheet(item: $practicing) { topic in
            FlashcardsView(topicName: topic.name, cards: topic.cards)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("My Topics").font(.headline).padding(12)
            List(store.topics, selection: $store.selectedTopicID) { topic in
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.name)
                    Text("\(topic.items.count) saved · \(topic.guide == nil ? "no guide yet" : "study guide ✓")")
                        .font(.caption).foregroundColor(.secondary)
                }
                .tag(topic.id)
            }
            Text("Press ⌥⌃3 on anything you're studying to add it here.")
                .font(.caption).foregroundColor(.secondary).padding(12)
        }
        .frame(width: 220)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sort what you study into topics").font(.title2.bold())
            Text("1. Open what you're studying: a Google Doc, a website, a PDF, anything.")
            Text("2. Press ⌥⌃3 (Option + Control + 3). Study Helper reads what's on the screen, makes notes and files them under the right topic by itself.")
            Text("3. Scrolled down to more? Press ⌥⌃3 again. It's added to the same page.")
            Text("4. When you're ready, open the topic and click **Create Study Guide** to get a guide, memory tricks and flashcards.")
        }
        .foregroundColor(.secondary)
    }

    private var sortBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sort into a topic").font(.headline)
            Text(store.pending?.title.isEmpty == false ? store.pending!.title : "Copied text")
                .font(.callout).foregroundColor(.secondary)
            HStack {
                TextField(store.suggesting ? "Choosing a topic…" : "Topic name", text: $store.suggestion)
                    .frame(minWidth: 200)
                if !store.topics.isEmpty {
                    Menu("My topics") {
                        ForEach(store.topics) { topic in
                            Button(topic.name) { store.suggestion = topic.name }
                        }
                    }
                    .fixedSize()
                }
                if store.suggesting { ProgressView().controlSize(.small) }
            }
            HStack {
                Button("Save to Topic") { store.savePending() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.working || store.suggesting)
                Button("Cancel") { store.cancelPending() }
                    .disabled(store.working)
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08))
        .cornerRadius(8)
    }

    @ViewBuilder
    private func topicDetail(_ topic: Topic) -> some View {
        Text(topic.name).font(.title.bold())
        HStack {
            Button(topic.guide == nil ? "Create Study Guide" : "Update Study Guide") {
                store.createStudyGuide(for: topic.id)
            }
            .disabled(store.working || topic.items.isEmpty)
            Button("Practice Flashcards (\(topic.cards.count))") { practicing = topic }
                .disabled(topic.cards.isEmpty)
            Button("Open in Notes") {
                try? AppleNotes.open(topic: topic.name,
                                     noteNamed: topic.guide == nil ? topic.items.last?.title
                                                                   : AppleNotes.guideNoteName(for: topic.name))
            }
            Spacer()
            Button("Delete Topic") { confirmDelete(topic) }
        }

        if let guide = topic.guide {
            GroupBox(label: Text("Study guide").font(.headline)) {
                MarkdownText(text: guide).padding(6)
            }
        }

        Text("Saved pages and notes").font(.headline).padding(.top, 6)
        ForEach(topic.items.reversed()) { item in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(.body.weight(.semibold))
                    Spacer()
                    Menu("Move to…") {
                        ForEach(store.topics.filter { $0.id != topic.id }) { other in
                            Button(other.name) { store.moveItem(item.id, from: topic.id, toTopicNamed: other.name) }
                        }
                        Divider()
                        Button("New topic…") {
                            if let name = askForTopicName() {
                                store.moveItem(item.id, from: topic.id, toTopicNamed: name)
                            }
                        }
                    }
                    .fixedSize()
                    Button {
                        store.deleteItem(item.id, from: topic.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete")
                }
                HStack {
                    Text(item.date, style: .date)
                    if let link = item.url, let url = URL(string: link) {
                        Link("Source", destination: url)
                    } else if let source = item.source {
                        Text("From \(source)")
                    }
                }
                .font(.caption).foregroundColor(.secondary)
                MarkdownText(text: item.notes)
            }
            .padding(10)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
        }
    }

    private func askForTopicName() -> String? {
        let alert = NSAlert()
        alert.messageText = "Move to a new topic"
        alert.informativeText = "Topic name:"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Move")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    private func confirmDelete(_ topic: Topic) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(topic.name)”?"
        alert.informativeText = "This deletes the topic and its saved notes from Study Helper (and your account). Notes already in the Notes app stay there."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { store.deleteTopic(topic.id) }
    }
}

/// Simple memorization practice: see the front, think of the answer, flip, then
/// "Got it" (done) or "Again" (comes back later in the round).
struct FlashcardsView: View {
    let topicName: String
    let cards: [Flashcard]
    @Environment(\.presentationMode) private var presentationMode
    @State private var queue: [Flashcard] = []
    @State private var flipped = false
    @State private var learned = 0
    @State private var started = false

    var body: some View {
        VStack(spacing: 16) {
            Text("\(topicName): Flashcards").font(.headline)
            if let card = queue.first {
                Text("\(learned) learned · \(queue.count) to go").font(.caption).foregroundColor(.secondary)
                VStack(spacing: 12) {
                    Text(card.front).font(.title2.bold()).multilineTextAlignment(.center)
                    if flipped {
                        Divider()
                        Text(card.back).font(.title3).multilineTextAlignment(.center)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 180)
                .background(Color.accentColor.opacity(0.08))
                .cornerRadius(12)
                .onTapGesture { flipped.toggle() }

                if flipped {
                    HStack {
                        Button("Again") { again() }
                        Button("Got it") { gotIt() }.keyboardShortcut(.defaultAction)
                    }
                } else {
                    Button("Show answer") { flipped = true }.keyboardShortcut(.space, modifiers: [])
                    Text("Say the answer in your head first, then check.")
                        .font(.caption).foregroundColor(.secondary)
                }
            } else {
                Text("All done! 🎉").font(.largeTitle)
                Text("You went through all \(cards.count) cards. Do another round tomorrow to make it stick.")
                    .multilineTextAlignment(.center).foregroundColor(.secondary)
                Button("Start over") { restart() }
            }
            Spacer()
            Button("Close") { presentationMode.wrappedValue.dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(width: 460, height: 420)
        .onAppear { if !started { restart() } }
    }

    private func restart() {
        queue = cards.shuffled()
        learned = 0
        flipped = false
        started = true
    }

    private func gotIt() {
        guard !queue.isEmpty else { return }
        queue.removeFirst()
        learned += 1
        flipped = false
    }

    private func again() {
        guard !queue.isEmpty else { return }
        let card = queue.removeFirst()
        // Bring it back a few cards later, so you see it again soon but not right away.
        queue.insert(card, at: min(3, queue.count))
        flipped = false
    }
}
