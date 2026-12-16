import AppKit
import SwiftUI

// MARK: - Explain window (⌥⌃1)

@MainActor
final class ExplainModel: ObservableObject {
    enum Mode { case explain, hint, check }

    let store: TopicStore
    /// Opens the topics window (set by the app).
    var showTopics: () -> Void = {}

    init(store: TopicStore) { self.store = store }

    @Published var question = ""
    @Published var myAnswer = ""
    @Published var reply = ""
    @Published var loading = false
    @Published var error: String?

    func load(from clipboard: String?) {
        guard let text = clipboard?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        if text != question {
            question = String(text.prefix(AppConfig.maxInputCharacters))
            myAnswer = ""
            reply = ""
            error = nil
        }
    }

    func run(_ mode: Mode) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            error = "Copy a question first (⌘C), or type one in the box."
            return
        }
        let ask: String
        switch mode {
        case .explain:
            ask = "<question>\n\(q)\n</question>\n\nExplain the idea behind this so I can work out the answer myself."
        case .hint:
            ask = "<question>\n\(q)\n</question>\n\nGive me one small hint (1-2 sentences) that points me in the right direction without giving the answer away."
        case .check:
            ask = """
            <question>
            \(q)
            </question>

            My answer and my reasoning: \(myAnswer.prefix(2000))

            Does my reasoning hold up? If it has a mistake, show me where my thinking goes \
            wrong and what idea I'm missing, but don't tell me which choice is right; I'll try again.
            """
        }

        loading = true
        error = nil
        Task {
            do {
                reply = try await AI.ask(system: Prompts.tutor, user: ask)
                if mode == .explain && store.autoSaveExplanations { saveToTopic(automatically: true) }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    func saveToTopic(automatically: Bool = false) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !reply.isEmpty else { return }
        store.receive(title: q.cleanedName(limit: 60), url: nil,
                      text: "Question I studied:\n\(q)\n\nExplanation:\n\(reply)",
                      autoSave: automatically)
        if !automatically { showTopics() }
    }
}

struct ExplainView: View {
    @ObservedObject var model: ExplainModel
    @ObservedObject var store: TopicStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Question or passage").font(.headline)
            TextEditor(text: $model.question)
                .font(.body)
                .frame(minHeight: 90)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))

            HStack {
                Button("Explain the idea") { model.run(.explain) }
                    .keyboardShortcut(.defaultAction)
                Button("Give me a hint") { model.run(.hint) }
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
            }
            .disabled(model.loading)

            Text("Check my thinking").font(.headline)
            HStack {
                TextField("My answer and why I picked it…", text: $model.myAnswer)
                Button("Check") { model.run(.check) }
                    .disabled(model.loading || model.myAnswer.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Divider()

            ScrollView { MarkdownText(text: model.reply) }
            if let error = model.error {
                Text(error).foregroundColor(.red).font(.callout)
            }

            Divider()

            HStack {
                Button("Save to a Topic") { model.saveToTopic() }
                    .disabled(model.reply.isEmpty)
                Toggle("Save every explanation automatically", isOn: $store.autoSaveExplanations)
                Spacer()
            }
        }
        .padding(16)
        .frame(minWidth: 480, minHeight: 500)
    }
}

// MARK: - Practice quiz window (⌥⌃2)

struct QuizQuestion: Identifiable {
    let id = UUID()
    var question: String
    var choices: [String] = []
    var correct: Int = -1
    var explanation: String = ""
    var picked: Int?
}

@MainActor
final class QuizModel: ObservableObject {
    @Published var notes = ""
    @Published var count = 5
    @Published var questions: [QuizQuestion] = []
    @Published var loading = false
    @Published var error: String?
    @Published var notice: String?

    var score: Int { questions.filter { $0.picked == $0.correct }.count }
    var answered: Int { questions.filter { $0.picked != nil }.count }

    func use(_ topic: Topic) {
        notes = topic.items.map { "\($0.title)\n\($0.notes)" }.joined(separator: "\n\n")
    }

    func generate() {
        var text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            error = "Paste your notes first, or pick one of your topics."
            return
        }
        notice = nil
        if text.count > AI.chunkSize {
            text = String(text.prefix(AI.chunkSize))
            notice = "The AI can only read about \(AI.chunkSize) characters at once, so this quiz covers the first part of your notes."
        }
        loading = true
        error = nil
        let ask = "<notes>\n\(text)\n</notes>\n\nWrite \(count) practice questions from these notes."
        Task {
            do {
                let reply = try await AI.ask(system: Prompts.quizMaker, user: ask, effort: "medium")
                let parsed = Self.parse(reply)
                if parsed.isEmpty { throw AIError.empty }
                questions = parsed
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    func pick(question index: Int, choice: Int) {
        guard questions.indices.contains(index), questions[index].picked == nil else { return }
        questions[index].picked = choice
    }

    /// Reads the "Q: / A) / Answer: / Why:" format. Skips any question that came back incomplete.
    static func parse(_ text: String) -> [QuizQuestion] {
        func matches(_ line: String, _ pattern: String) -> Range<String.Index>? {
            line.range(of: pattern, options: [.regularExpression, .caseInsensitive])
        }
        let letters = Array("ABCDEF")
        var result: [QuizQuestion] = []
        var current: QuizQuestion?

        func finish() {
            if let q = current, q.choices.count >= 2, q.choices.indices.contains(q.correct) {
                result.append(q)
            }
            current = nil
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            if line.isEmpty { continue }
            if let r = matches(line, #"^(Q|Question)\s*\d*\s*[:.)]\s*"#) {
                finish()
                current = QuizQuestion(question: String(line[r.upperBound...]))
            } else if let r = matches(line, #"^\(?[A-F][).:]\s+"#), current != nil {
                current?.choices.append(String(line[r.upperBound...]))
            } else if let r = matches(line, #"^(Correct\s+)?Answer\s*:\s*"#), current != nil {
                let rest = line[r.upperBound...].uppercased()
                if let letter = rest.first(where: { letters.contains($0) }),
                   let index = letters.firstIndex(of: letter) {
                    current?.correct = index
                }
            } else if let r = matches(line, #"^(Why|Explanation)\s*:\s*"#), current != nil {
                current?.explanation = String(line[r.upperBound...])
            } else if current != nil, !(current?.explanation.isEmpty ?? true) {
                current?.explanation += " " + line
            }
        }
        finish()
        return result
    }
}

struct QuizView: View {
    @ObservedObject var model: QuizModel
    @ObservedObject var store: TopicStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your notes").font(.headline)
                Spacer()
                if !store.topics.isEmpty {
                    Menu("Use a topic") {
                        ForEach(store.topics) { topic in
                            Button(topic.name) { model.use(topic) }
                        }
                    }
                    .fixedSize()
                }
            }
            TextEditor(text: $model.notes)
                .font(.body)
                .frame(minHeight: 100, maxHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))

            HStack {
                Stepper("Questions: \(model.count)", value: $model.count, in: 3...10)
                    .fixedSize()
                Button(model.questions.isEmpty ? "Make my quiz" : "New quiz") { model.generate() }
                    .keyboardShortcut(.defaultAction)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                if !model.questions.isEmpty {
                    Text("Score: \(model.score)/\(model.answered)").font(.headline)
                }
            }
            .disabled(model.loading)

            if let notice = model.notice {
                Text(notice).font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.error {
                Text(error).foregroundColor(.red).font(.callout)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(model.questions.enumerated()), id: \.element.id) { index, question in
                        questionView(index: index, question: question)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 600)
    }

    @ViewBuilder
    private func questionView(index: Int, question: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(index + 1). \(question.question)").font(.body.weight(.semibold))
            ForEach(Array(question.choices.enumerated()), id: \.offset) { choiceIndex, choice in
                Button {
                    model.pick(question: index, choice: choiceIndex)
                } label: {
                    HStack {
                        Text("\(["A", "B", "C", "D", "E", "F"][min(choiceIndex, 5)]). \(choice)")
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if question.picked != nil && choiceIndex == question.correct { Text("✓") }
                        if question.picked == choiceIndex && choiceIndex != question.correct { Text("✗") }
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .background(background(for: question, choice: choiceIndex))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
            if question.picked != nil && !question.explanation.isEmpty {
                Text(question.explanation).font(.callout).foregroundColor(.secondary)
            }
        }
    }

    private func background(for question: QuizQuestion, choice: Int) -> Color {
        guard let picked = question.picked else { return Color.secondary.opacity(0.1) }
        if choice == question.correct { return Color.green.opacity(0.25) }
        if choice == picked { return Color.red.opacity(0.25) }
        return Color.secondary.opacity(0.1)
    }
}

// MARK: - Settings and account

struct SettingsView: View {
    @ObservedObject var account: AccountManager
    @State private var claudeKey = Keychain.get(AI.claudeKeyName) ?? ""
    @State private var aiStatus = AI.statusText
    @State private var email = ""
    @State private var password = ""
    @State private var screenAllowed = ScreenCapture.hasPermission

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Account").font(.headline)
            accountSection

            Divider()

            Text("AI").font(.headline)
            Text(aiStatus)
                .foregroundColor(AI.onDevice || Keychain.get(AI.claudeKeyName) != nil ? .green : .orange)
                .fixedSize(horizontal: false, vertical: true)
            Text("Claude API key (optional, only for Macs without Apple Intelligence; stored in your Keychain):")
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                SecureField("sk-ant-…", text: $claudeKey)
                Button("Save") {
                    Keychain.set(AI.claudeKeyName, claudeKey.trimmingCharacters(in: .whitespacesAndNewlines))
                    aiStatus = AI.statusText
                }
            }

            Divider()

            Text("Screen reading (for ⌥⌃3)").font(.headline)
            if screenAllowed {
                Text("On. ⌥⌃3 can read the window you're looking at.").foregroundColor(.green)
            } else {
                Text("Off. ⌥⌃3 needs this to read Google Docs, websites and files on your screen.")
                    .foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Turn On Screen Reading") {
                        ScreenCapture.requestPermission()
                        ScreenCapture.openPermissionSettings()
                    }
                    Button("Check Again") { screenAllowed = ScreenCapture.hasPermission }
                }
                Text("In the window that opens, turn on Study Helper (or click + and pick it from Applications). Then quit Study Helper from its 🎓 menu and open it again.")
                    .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Text("Shortcuts").font(.headline)
            Text("⌥⌃1   Explain the question you copied")
            Text("⌥⌃2   Practice quiz")
            Text("⌥⌃3   Save what's on screen to a topic")
            Text("⌥⌃0   Hide or show the menu bar icon")
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            aiStatus = AI.statusText
            screenAllowed = ScreenCapture.hasPermission
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        if !AppConfig.accountsEnabled {
            Text("Accounts aren't turned on in this copy of Study Helper. Your topics are saved on this Mac and in the Notes app.")
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if let signedInEmail = account.email {
            Text("Signed in as **\(signedInEmail)**. Your topics and study guides are saved to your account, so they follow you to any Mac you sign in on.")
                .fixedSize(horizontal: false, vertical: true)
            if let synced = account.lastSynced {
                Text("Last saved to your account: \(synced.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack {
                Button("Sync now") { Task { await account.sync() } }
                Button("Sign out") { account.signOut() }
                Spacer()
                Button("Delete my cloud copy") { confirmDeleteCloud() }
            }
            .disabled(account.busy)
        } else {
            Text("Make a free account with your email to keep your topics safe and use them on other Macs.")
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Email", text: $email)
                .textContentType(.username)
            SecureField("Password (at least 10 characters)", text: $password)
                .textContentType(.password)
            HStack {
                Button("Sign in") { account.signIn(email: email, password: password); password = "" }
                    .keyboardShortcut(.defaultAction)
                Button("Create account") { account.signUp(email: email, password: password); password = "" }
                Spacer()
                Button("Forgot password?") { account.resetPassword(email: email) }
                    .buttonStyle(.link)
            }
            .disabled(account.busy)
        }
        if account.busy { ProgressView().controlSize(.small) }
        if let status = account.status {
            Text(status)
                .font(.callout)
                .foregroundColor(account.statusIsError ? .red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func confirmDeleteCloud() {
        let alert = NSAlert()
        alert.messageText = "Delete your topics from your account?"
        alert.informativeText = "Your topics stay on this Mac. This only removes the copy saved in your account."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { account.deleteCloudData() }
    }
}
