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
    // These labels are part of the question the model sees; the wording was tuned on Tests/judge-cases.tsv.
    case video = "YouTube video"
    case page = "Web page"
    case site = "Website"
    case chatTitle = "AI chat conversation"
    case prompt = "Message to an AI chatbot"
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
    You check whether something matches the task the user is working on. \
    Be accurate: things about the task's own subject are on-task.
    """

    /// Judges one item. Throws JudgeError.
    public static func judge(task: String, kind: JudgeKind, content: String) async throws -> TaskVerdict {
        let content = String(content.prefix(1500))
        let prompt = "Task: \(task)\n\(kind.rawValue): \(content)"
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            // Guided generation: the model fills in typed fields instead of writing free text.
            // On Tests/judge-cases.tsv this beat asking for "ALLOW"/"BLOCK" in text (24 to 27 of 32).
            // The model reads "build and test the Deadbolt app" as only building and testing, and
            // blocks "how should I license Deadbolt?". When the item names the task's project, ask
            // with wording that counts every part of the project. (Used for every item, that wording
            // let Steam and Instagram captions through for other tasks, so it's only used here.)
            let onTask: Bool, subject: String
            if taskNameMentioned(task: task, in: content) != nil {
                let check = try await run { session in
                    try await session.respond(to: prompt, generating: ProjectTaskCheck.self,
                                              options: GenerationOptions(sampling: .greedy)).content
                } instructions: { judgeInstructions }
                (onTask, subject) = (check.onTask, check.subject)
            } else {
                let check = try await run { session in
                    try await session.respond(to: prompt, generating: TaskCheck.self,
                                              options: GenerationOptions(sampling: .greedy)).content
                } instructions: { judgeInstructions }
                (onTask, subject) = (check.onTask, check.subject)
            }
            return TaskVerdict(allowed: onTask,
                               reason: onTask ? "About \(subject)." : "This is about \(subject), not your task.")
        }
        #endif
        throw JudgeError.unavailable(unavailableReason ?? "unsupported")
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
            return try await run { session in
                try await session.respond(to: prompt, options: GenerationOptions(sampling: .greedy)).content
            } instructions: { instructions }
        }
        #endif
        throw JudgeError.unavailable(unavailableReason ?? "unsupported")
    }

    #if canImport(FoundationModels)
    /// A fresh session per question (so one answer can't sway the next), with errors mapped to JudgeError.
    @available(macOS 26.0, *)
    static func run<T>(_ body: (LanguageModelSession) async throws -> T, instructions: () -> String) async throws -> T {
        if let why = unavailableReason { throw JudgeError.unavailable(why) }
        // The default guardrails refuse harmless inputs ("khanacademy.org", "gaming laptops")
        // often enough to matter. We only classify text, so the permissive setting fits.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions())
        do {
            return try await body(session)
        } catch let e as LanguageModelSession.GenerationError {
            if case .rateLimited = e { throw JudgeError.busy }
            if case .assetsUnavailable = e { throw JudgeError.unavailable("model assets unavailable") }
            throw JudgeError.failed("\(e)")
        } catch {
            throw JudgeError.failed("\(error)")
        }
    }
    #endif
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct TaskCheck {
    // Field order is generation order: writing down the task's subject first made the
    // verdicts sturdier (32/32 on Tests/judge-cases.tsv, and stable across type names).
    @Guide(description: "What the task is about: its subject and the kinds of things it involves, in a few words")
    var taskSubject: String
    @Guide(description: "The subject of the item, in a few words")
    var subject: String
    @Guide(description: "true if the item is about the same subject as the task, or helps get the task done (a tool, reference, plan, or calm study music). false if it is about anything else, such as entertainment, games, sport, shopping, travel, pets, or jokes, poems and captions about other things.")
    var onTask: Bool
}
#endif

/// Common distracting sites, offered when planning a Task mode block. The model keeps
/// the ones a task needs (a "make a TikTok video" task keeps tiktok.com).
public let commonDistractingSites: [String] = [
    "netflix.com", "primevideo.com", "disneyplus.com", "hulu.com", "max.com", "twitch.tv", "kick.com",
    "tiktok.com", "instagram.com", "facebook.com", "x.com", "reddit.com", "9gag.com", "tumblr.com",
    "pinterest.com", "snapchat.com", "discord.com", "amazon.com", "ebay.com", "aliexpress.com",
    "espn.com", "bleacherreport.com", "steampowered.com", "store.epicgames.com", "roblox.com",
    "chess.com", "lichess.org", "poki.com", "crazygames.com", "buzzfeed.com", "dailymail.co.uk",
]

#if canImport(FoundationModels)
/// TaskCheck for items that name the task's project: any part of the project counts.
@available(macOS 26.0, *)
@Generable
struct ProjectTaskCheck {
    @Guide(description: "What the task is about: the project, product or subject it works on (a name like 'the Deadbolt app' if it has one) and the kinds of things it involves, in a few words")
    var taskSubject: String
    @Guide(description: "The subject of the item, in a few words")
    var subject: String
    @Guide(description: "true if the item is about the same subject or project as the task, any part of it (for a project: its code, design, icon, license, permissions, publishing or marketing), or helps get the task done. false if it only mentions the project but asks for something else, such as entertainment, games, sport, shopping, travel, or jokes, poems and stories about other things.")
    var onTask: Bool
}
#endif
