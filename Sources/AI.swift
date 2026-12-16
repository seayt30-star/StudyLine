import Foundation
#if canImport(FoundationModels) && !NO_APPLE_AI
import FoundationModels
#endif

enum AIError: LocalizedError {
    case none(String), api(String), refusal, empty, tooLong

    var errorDescription: String? {
        switch self {
        case .none(let why): return why
        case .api(let message): return "AI error: \(message)"
        case .refusal: return "The AI declined this one. Try rephrasing it."
        case .empty: return "No answer came back. Try again."
        case .tooLong: return "That's too much text at once. Try a smaller piece."
        }
    }
}

/// Picks the AI: Apple Intelligence on this Mac (free, no key) first, a Claude API key second.
enum AI {
    static let claudeKeyName = "anthropicKey"

    static var onDevice: Bool {
        #if canImport(FoundationModels) && !NO_APPLE_AI
        if #available(macOS 26.0, *) { return AppleAI.isAvailable }
        #endif
        return false
    }

    /// How much text the on-device model reads at once (its memory is small).
    static let onDeviceChunk = 4000

    /// How much text to send per request with the current AI.
    static var chunkSize: Int { onDevice ? onDeviceChunk : AppConfig.maxInputCharacters }

    static var statusText: String {
        if onDevice { return "Using Apple Intelligence on this Mac. Free, private, no API key needed." }
        if Keychain.get(claudeKeyName) != nil { return "Using Claude with your API key." }
        return "No AI available yet. \(appleAIProblem) Or add a Claude API key below."
    }

    static var appleAIProblem: String {
        #if canImport(FoundationModels) && !NO_APPLE_AI
        if #available(macOS 26.0, *) { return AppleAI.problem }
        #endif
        return "Apple Intelligence needs macOS 26 or later on a Mac with Apple silicon (M1 or newer)."
    }

    static func ask(system: String, user: String, effort: String = "low") async throws -> String {
        guard user.count <= AppConfig.maxInputCharacters + 2000 else { throw AIError.tooLong }
        #if canImport(FoundationModels) && !NO_APPLE_AI
        if #available(macOS 26.0, *), AppleAI.isAvailable {
            return try await AppleAI.respond(instructions: system, prompt: user)
        }
        #endif
        if let key = Keychain.get(claudeKeyName) {
            return try await Claude.send(key: key, system: system, user: user, effort: effort)
        }
        throw AIError.none("No AI is available. \(appleAIProblem) Or add a Claude API key in Settings.")
    }
}

#if canImport(FoundationModels) && !NO_APPLE_AI
@available(macOS 26.0, *)
enum AppleAI {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var problem: String {
        switch SystemLanguageModel.default.availability {
        case .available:
            return ""
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings → Apple Intelligence & Siri."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading. Try again in a few minutes."
        case .unavailable(.deviceNotEligible):
            return "This Mac can't run Apple Intelligence."
        default:
            return "Apple Intelligence isn't available on this Mac right now."
        }
    }

    static func respond(instructions: String, prompt: String) async throws -> String {
        let session = LanguageModelSession(instructions: instructions)
        do {
            let text = try await session.respond(to: prompt).content
            guard !text.isEmpty else { throw AIError.empty }
            return text
        } catch let error as AIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AIError.api("Apple Intelligence: \(error.localizedDescription)")
        }
    }
}
#endif

/// Claude over HTTPS (there is no official Swift SDK). Only used when Apple Intelligence isn't available.
enum Claude {
    static let model = "claude-opus-5-5"

    static func send(key: String, system: String, user: String, effort: String) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "messages": [["role": "user", "content": user]],
            "output_config": ["effort": effort],
            // If a safety check declines, let the API retry on a suitable fallback model.
            "fallbacks": "default",
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let message = (json["error"] as? [String: Any])?["message"] as? String
            throw AIError.api(message ?? "HTTP \(http.statusCode)")
        }
        if json["stop_reason"] as? String == "refusal" { throw AIError.refusal }

        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else { throw AIError.empty }
        return text
    }
}
