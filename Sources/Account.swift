import Foundation

/// Email accounts (Supabase Auth) and syncing a person's topics to their account.
///
/// Security:
/// - Passwords are sent once over HTTPS to sign in and are never stored.
/// - Only the sign-in "refresh token" is kept, in the Keychain, on this Mac only.
/// - Each account can read and write only its own row (row-level security in accounts/setup.sql).
@MainActor
final class AccountManager: ObservableObject {
    @Published private(set) var email: String?
    @Published var busy = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published private(set) var lastSynced: Date?

    weak var store: TopicStore?

    private struct Session {
        let accessToken: String
        let expiry: Date
        let userID: String
    }

    private var session: Session?
    private var uploadTask: Task<Void, Never>?
    private static let refreshTokenKey = "accountRefreshToken"

    var signedIn: Bool { email != nil && Keychain.get(Self.refreshTokenKey) != nil }

    init() {
        if AppConfig.accountsEnabled, Keychain.get(Self.refreshTokenKey) != nil {
            email = UserDefaults.standard.string(forKey: "accountEmail")
        }
    }

    // MARK: Signing in and out

    func signUp(email: String, password: String) {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard Self.looksLikeEmail(email) else { return report("Enter a valid email address.", isError: true) }
        guard password.count >= 10 else { return report("Use a password with at least 10 characters.", isError: true) }
        perform {
            let json = try await self.post("/auth/v1/signup", body: ["email": email, "password": password])
            if json["access_token"] != nil {
                try self.startSession(json, email: email)
                await self.sync()
                self.report("Account created. You're signed in as \(email).")
            } else {
                self.report("Almost done: check \(email) for a confirmation link, then come back and sign in.")
            }
        }
    }

    func signIn(email: String, password: String) {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard Self.looksLikeEmail(email), !password.isEmpty else {
            return report("Enter your email and password.", isError: true)
        }
        perform {
            let json = try await self.post("/auth/v1/token?grant_type=password",
                                           body: ["email": email, "password": password])
            try self.startSession(json, email: email)
            await self.sync()
            self.report("Signed in as \(email). Your topics are saved to your account.")
        }
    }

    func resetPassword(email: String) {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard Self.looksLikeEmail(email) else { return report("Enter your email address first.", isError: true) }
        perform {
            _ = try await self.post("/auth/v1/recover", body: ["email": email])
            self.report("If \(email) has an account, a password reset email is on its way.")
        }
    }

    func signOut() {
        let token = session?.accessToken
        clearSession()
        report("Signed out. Your topics stay on this Mac.")
        if let token {
            Task { _ = try? await self.post("/auth/v1/logout", body: [:], token: token) }
        }
    }

    /// Deletes this account's saved copy in the cloud (topics stay on this Mac).
    func deleteCloudData() {
        perform {
            let (token, userID) = try await self.validToken()
            _ = try await self.request("/rest/v1/study_data?user_id=eq.\(userID)", method: "DELETE", token: token)
            self.report("Deleted your topics from your account. They're still on this Mac.")
        }
    }

    private func startSession(_ json: [String: Any], email: String) throws {
        guard let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any],
              let userID = user["id"] as? String else {
            throw AccountError("Unexpected reply from the sign-in server.")
        }
        let expiresIn = json["expires_in"] as? Double ?? 3600
        session = Session(accessToken: access, expiry: Date().addingTimeInterval(expiresIn - 60), userID: userID)
        Keychain.set(Self.refreshTokenKey, refresh)
        UserDefaults.standard.set(email, forKey: "accountEmail")
        self.email = email
    }

    private func clearSession() {
        uploadTask?.cancel()
        session = nil
        Keychain.set(Self.refreshTokenKey, nil)
        UserDefaults.standard.removeObject(forKey: "accountEmail")
        email = nil
    }

    /// A current access token, refreshing it when it has expired.
    private func validToken() async throws -> (String, String) {
        if let session, session.expiry > Date() { return (session.accessToken, session.userID) }
        guard let refresh = Keychain.get(Self.refreshTokenKey), let email else {
            throw AccountError("Please sign in again.")
        }
        do {
            let json = try await post("/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": refresh])
            try startSession(json, email: email)
        } catch {
            clearSession()
            throw AccountError("Your sign-in expired. Please sign in again.")
        }
        guard let session else { throw AccountError("Please sign in again.") }
        return (session.accessToken, session.userID)
    }

    // MARK: Syncing

    /// Downloads the account's copy, merges it with this Mac's, and uploads the result.
    func sync() async {
        guard AppConfig.accountsEnabled, signedIn, let store else { return }
        do {
            let (token, userID) = try await validToken()
            let raw = try await request("/rest/v1/study_data?select=data&user_id=eq.\(userID)", method: "GET", token: token)
            var cloud = StudyData()
            if let rows = try JSONSerialization.jsonObject(with: raw) as? [[String: Any]],
               let first = rows.first?["data"],
               JSONSerialization.isValidJSONObject(first) {
                let bytes = try JSONSerialization.data(withJSONObject: first)
                cloud = (try? StudyData.decoder.decode(StudyData.self, from: bytes)) ?? StudyData()
            }
            let merged = StudyData.merge(store.data, cloud)
            store.replaceAll(with: merged)
            try await upload(merged)
        } catch {
            report("Couldn't sync: \(error.localizedDescription)", isError: true)
        }
    }

    /// Uploads a couple of seconds after the last change, so quick edits go up together.
    func scheduleUpload(_ data: StudyData) {
        guard AppConfig.accountsEnabled, signedIn else { return }
        uploadTask?.cancel()
        uploadTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            do {
                try await upload(data)
            } catch {
                report("Couldn't save to your account: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func upload(_ data: StudyData) async throws {
        let (token, userID) = try await validToken()
        let encoded = try JSONSerialization.jsonObject(with: StudyData.encoder.encode(data))
        let row: [String: Any] = [
            "user_id": userID,
            "data": encoded,
            "updated_at": ISO8601DateFormatter().string(from: Date()),
        ]
        _ = try await request("/rest/v1/study_data", method: "POST", body: row, token: token,
                              headers: ["Prefer": "resolution=merge-duplicates,return=minimal"])
        lastSynced = Date()
    }

    // MARK: HTTP

    struct AccountError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard AppConfig.accountsEnabled else {
            return report("Accounts aren't set up in this copy of Study Helper.", isError: true)
        }
        busy = true
        report(nil)
        Task {
            do { try await work() } catch { report(error.localizedDescription, isError: true) }
            busy = false
        }
    }

    private func report(_ message: String?, isError: Bool = false) {
        status = message
        statusIsError = isError
    }

    private func post(_ path: String, body: [String: Any], token: String? = nil) async throws -> [String: Any] {
        let data = try await request(path, method: "POST", body: body, token: token)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func request(_ path: String, method: String, body: Any? = nil, token: String? = nil,
                         headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: AppConfig.supabaseURL + path), url.scheme == "https" else {
            throw AccountError("The account server address is wrong.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token ?? AppConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AccountError("No reply from the server.") }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let message = json["msg"] as? String ?? json["error_description"] as? String
                ?? json["message"] as? String ?? "Server error (\(http.statusCode))."
            if http.statusCode == 429 { throw AccountError("Too many tries. Wait a few minutes and try again.") }
            throw AccountError(message)
        }
        return data
    }

    private static func looksLikeEmail(_ text: String) -> Bool {
        text.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil && text.count <= 254
    }
}
