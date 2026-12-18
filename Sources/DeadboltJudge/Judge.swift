// The on-device model that decides what fits the task.
//
// Uses Apple's Foundation Models (macOS 26 with Apple Intelligence turned on).
// Nothing leaves the Mac. On older systems, or with Apple Intelligence off, every
// call reports `.unavailable`, and the agent falls back to blocking the things it
// would otherwise have checked (AI chats, videos) rather than letting them through.

import Foundation
import DeadboltCore
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum JudgeKind: String {
    case video = "YouTube video"
    case page = "web page"
    case site = "website"
    case chatTitle = "AI chat conversation"
    case prompt = "message the user is about to send to an AI chatbot"
}

public enum JudgeError: Error, CustomStringConvertible {
    /// No model on this Mac (old macOS, Apple Intelligence off, model still downloading).
    case unavailable(String)
    /// The system is limiting how often a background app may use the model. Try later.
    case busy
    /// Anything else (including the model refusing to look at the text).
    case failed(String)

    public var description: String {
        switch self {
        case .unavailable(let why): "on-device model unavailable: \(why)"
        case .busy: "on-device model is rate-limited, try again shortly"
        case .failed(let why): "model error: \(why)"
        }
    }
}

public enum Judge {
    /// nil when the model can be used, otherwise why not (in words for the UI).
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is turned off (System Settings → Apple Intelligence & Siri)."
            case .unavailable(.deviceNotEligible): return "This Mac can't run Apple Intelligence."
            case .unavailable(.modelNotReady): return "The on-device model is still downloading."
            case .unavailable(let other): return "The on-device model isn't available (\(other))."
            }
        }
        #endif
        return "Task mode needs macOS 26 or later."
    }

    public static var isAvailable: Bool { unavailableReason == nil }

    static let judgeInstructions = """
    You are the focus filter in a blocker app. The user committed to one task for this work session. \
    You are shown one thing they are about to watch, open or send. Decide whether it plausibly helps with the task.
    ALLOW: learning material, references, tools, documentation, and anything that plausibly serves the task, \
    even indirectly. Questions to an AI chatbot about the task's subject are allowed.
    BLOCK: entertainment, gaming, celebrity or gossip, sport, shopping, social feeds, and anything clearly \
    unrelated to the task. Requests to an AI chatbot for jokes, stories, poems or chat about other topics are blocked \
    unless they are about the task's subject.
    If you are unsure, ALLOW.
    Reply with exactly two lines. Line 1: ALLOW or BLOCK. Line 2: the reason, at most 10 words, addressed to the user.
    """

    /// Judges one item. Throws JudgeError.
    public static func judge(task: String, kind: JudgeKind, content: String) async throws -> TaskVerdict {
        let content = String(content.prefix(1500))
        let text = try await ask(instructions: judgeInstructions, prompt: """
        Task: \(task)
        \(kind.rawValue.prefix(1).uppercased() + kind.rawValue.dropFirst()): \(content)
        """)
        return parseVerdict(text)
    }

    /// "BLOCK\nNot about physics" -> blocked, reason. Anything without a clear BLOCK is allowed.
    public static func parseVerdict(_ text: String) -> TaskVerdict {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let first = (lines.first ?? "").uppercased()
        let blocked = first.hasPrefix("BLOCK") || (!first.hasPrefix("ALLOW") && first.contains("BLOCK"))
        var reason = lines.dropFirst().first ?? ""
        if reason.isEmpty, let colon = lines.first?.firstIndex(where: { $0 == ":" || $0 == "-" }) {
            reason = String(lines[0][lines[0].index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        if reason.lowercased().hasPrefix("reason:") { reason = String(reason.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        return TaskVerdict(allowed: !blocked, reason: String(reason.prefix(120)))
    }

    // MARK: Planning a block from a task

    static let planInstructions = """
    You help someone set up a focus block. Given their task and a numbered list, reply with the numbers of the \
    items that would distract from the task and are not needed for it: games, streaming, social media, chat apps \
    unrelated to work, shopping. Keep anything the task plausibly needs, and anything you aren't sure about. \
    Reply with the numbers only, separated by commas, or NONE.
    """

    /// Picks which of `items` (app names or domains) to block for this task.
    public static func pickDistractions(task: String, items: [String], what: String) async throws -> [String] {
        var picked: [String] = []
        // The model's context is small: ask about a few dozen at a time.
        for start in stride(from: 0, to: items.count, by: 40) {
            let chunk = Array(items[start..<min(start + 40, items.count)])
            let list = chunk.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            let text = try await ask(instructions: planInstructions, prompt: "Task: \(task)\n\(what):\n\(list)")
            picked += parseNumbers(text, count: chunk.count).map { chunk[$0] }
        }
        return picked
    }

    static func parseNumbers(_ text: String, count: Int) -> [Int] {
        var seen = Set<Int>()
        return text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            .filter { (1...count).contains($0) && seen.insert($0).inserted }.map { $0 - 1 }
    }

    // MARK: Model call

    static func ask(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if let why = unavailableReason { throw JudgeError.unavailable(why) }
            // A fresh session per question, so one answer can't sway the next.
            let session = LanguageModelSession(instructions: instructions)
            do {
                return try await session.respond(to: prompt, options: GenerationOptions(sampling: .greedy)).content
            } catch let e as LanguageModelSession.GenerationError {
                if case .rateLimited = e { throw JudgeError.busy }
                if case .assetsUnavailable = e { throw JudgeError.unavailable("model assets unavailable") }
                throw JudgeError.failed("\(e)")
            } catch {
                throw JudgeError.failed("\(error)")
            }
        }
        #endif
        throw JudgeError.unavailable(unavailableReason ?? "unsupported")
    }
}

/// Common distracting sites, offered when planning a Task mode block. The model keeps
/// the ones a task needs (a "make a TikTok video" task keeps tiktok.com).
public let commonDistractingSites: [String] = [
    "netflix.com", "primevideo.com", "disneyplus.com", "hulu.com", "max.com", "twitch.tv", "kick.com",
    "tiktok.com", "instagram.com", "facebook.com", "x.com", "reddit.com", "9gag.com", "tumblr.com",
    "pinterest.com", "snapchat.com", "discord.com", "amazon.com", "ebay.com", "aliexpress.com",
    "espn.com", "bleacherreport.com", "steampowered.com", "store.epicgames.com", "roblox.com",
    "chess.com", "lichess.org", "poki.com", "crazygames.com", "buzzfeed.com", "dailymail.co.uk",
]
