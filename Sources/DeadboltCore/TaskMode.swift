import Foundation

// Task mode: what gets checked against the task, and at what granularity.
// Nothing here calls the model; it only decides *what* to ask about, so it can be
// tested on any Mac. The model lives in DeadboltJudge.

/// AI chat sites. Their prompts are checked before they're sent, and their
/// conversation titles (which these sites set from the first message) are checked too.
public let aiChatDomains: [String] = [
    "claude.ai", "chatgpt.com", "chat.openai.com", "gemini.google.com", "aistudio.google.com",
    "copilot.microsoft.com", "perplexity.ai", "chat.deepseek.com", "grok.com", "chat.mistral.ai",
    "poe.com", "meta.ai", "character.ai", "pi.ai", "huggingface.co/chat",
]

/// AI chat desktop apps. Their prompts are checked before they're sent.
public let aiChatApps: [String] = [
    "com.anthropic.claudefordesktop", "com.openai.chat", "com.perplexity.mac", "com.google.Gemini",
    "com.microsoft.copilot-macos", "ai.x.grok",
]

/// Never checked: you need these to get anything done, and judging a search page or a
/// login page by its title would mostly produce wrong blocks.
let neutralDomains: [String] = [
    "google.com", "bing.com", "duckduckgo.com", "search.brave.com", "ecosia.org", "kagi.com",
    "accounts.google.com", "appleid.apple.com", "icloud.com", "login.microsoftonline.com",
    "localhost", "127.0.0.1",
]

/// Sites where one page can be on-task and the next one not, so each page is
/// judged on its own instead of the whole domain.
let perPageDomains: [String] = [
    "reddit.com", "x.com", "twitter.com", "quora.com", "medium.com", "substack.com",
    "tiktok.com", "instagram.com", "facebook.com", "twitch.tv", "news.ycombinator.com",
]

/// What a tab is, as far as Task mode cares.
public enum TaskTarget: Equatable {
    /// Not checked (block page, browser pages, search engines, sign-in pages).
    case skip
    /// Always blocked in Task mode: endless feeds no task needs.
    case alwaysOffTask(reason: String)
    /// A YouTube video, judged by its title.
    case video(id: String)
    /// An AI chat page. Judged by the conversation title once the site sets one.
    case aiChat(domain: String)
    /// A page on a site where every page is judged separately.
    case page(key: String)
    /// Anything else: judged once per domain.
    case domain(String)

    /// Cache key for the verdict, or nil if there is nothing to judge.
    public func cacheKey(title: String) -> String? {
        switch self {
        case .skip, .alwaysOffTask: return nil
        case .video(let id): return "video:\(id)"
        case .aiChat(let d): return "chat:\(d):\(title.lowercased())"
        case .page(let key): return "page:\(key)"
        case .domain(let d): return "domain:\(d)"
        }
    }
}

private func host(_ url: URL) -> String? {
    guard var h = url.host?.lowercased() else { return nil }
    if h.hasPrefix("www.") { h.removeFirst(4) }
    if h.hasPrefix("m.") { h.removeFirst(2) }
    return h
}

private func matches(_ host: String, _ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

public func isAIChatURL(_ raw: String) -> String? {
    guard let url = URL(string: raw), let h = host(url) else { return nil }
    let path = url.path.lowercased()
    for d in aiChatDomains {
        let parts = d.split(separator: "/", maxSplits: 1)
        guard matches(h, String(parts[0])) else { continue }
        if parts.count == 2 && !path.hasPrefix("/" + parts[1]) { continue }
        return d
    }
    return nil
}

/// Classifies a browser tab URL for Task mode.
public func taskTarget(forURL raw: String, blockPagePrefix: String = "") -> TaskTarget {
    let lower = raw.lowercased()
    if !blockPagePrefix.isEmpty && lower.hasPrefix(blockPagePrefix) { return .skip }
    guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
          let h = host(url) else { return .skip }
    if let d = isAIChatURL(raw) { return .aiChat(domain: d) }
    if neutralDomains.contains(where: { matches(h, $0) }) { return .skip }

    if matches(h, "youtube.com") || h == "youtu.be" {
        let path = url.path
        if path.hasPrefix("/shorts") { return .alwaysOffTask(reason: "YouTube Shorts") }
        if h == "youtu.be" {
            let id = String(path.dropFirst())
            return id.isEmpty ? .skip : .video(id: id)
        }
        if path == "/watch", let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty {
            return .video(id: v)
        }
        // Search results, channels, playlists and the home page are allowed;
        // only what you actually watch is judged.
        return .skip
    }
    if let d = perPageDomains.first(where: { matches(h, $0) }) {
        let path = url.path
        if path.isEmpty || path == "/" { return .alwaysOffTask(reason: "the \(d) feed") }
        return .page(key: d + path.lowercased())
    }
    return .domain(h)
}

/// Strips what browsers and sites add around the real title:
/// "(3) Projectile Motion - YouTube" -> "Projectile Motion".
public func cleanTitle(_ title: String) -> String {
    var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("("), let close = t.firstIndex(of: ")"), t[t.index(after: t.startIndex)..<close].allSatisfy(\.isNumber) {
        t = String(t[t.index(after: close)...]).trimmingCharacters(in: .whitespaces)
    }
    for suffix in [" - YouTube", " - Claude", " | ChatGPT", " - ChatGPT", " - Gemini", " - Perplexity", " : r/", " | Reddit"] {
        if let r = t.range(of: suffix, options: [.backwards, .caseInsensitive]) {
            t = String(t[..<r.lowerBound]); break
        }
    }
    return t.trimmingCharacters(in: .whitespaces)
}

/// Titles a page shows before it has a real one: nothing to judge yet.
public func isPlaceholderTitle(_ title: String) -> Bool {
    let t = cleanTitle(title).lowercased()
    let generic: Set<String> = ["", "youtube", "claude", "chatgpt", "gemini", "google gemini", "perplexity", "copilot",
                                "microsoft copilot", "deepseek", "grok", "new chat", "new conversation", "untitled",
                                "loading…", "loading...", "reddit", "x", "twitter", "meta ai", "poe", "home", "le chat"]
    if generic.contains(t) { return true }
    return t.hasPrefix("http://") || t.hasPrefix("https://")
}

/// The block page with a reason, e.g. "Off-task: MrBeast Survives 100 Days".
public func blockPageURL(reason: String?) -> String {
    let base = URL(fileURLWithPath: Paths.blockPage).absoluteString
    guard let reason, !reason.isEmpty,
          let q = reason.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return base }
    return base + "?why=" + q
}

/// A verdict from the model, cached by the agent.
public struct TaskVerdict: Codable, Equatable {
    public var allowed: Bool
    public var reason: String
    public init(allowed: Bool, reason: String) { self.allowed = allowed; self.reason = reason }
}

// MARK: - Project names

/// Capitalised words that name platforms, tools or common things rather than the user's own
/// project, so mentioning them doesn't make something on-task ("Mac games", "YouTube video").
private let commonNames: Set<String> = [
    "mac", "macos", "iphone", "ipad", "ios", "android", "windows", "linux", "apple", "google", "microsoft",
    "app", "apps", "youtube", "chrome", "safari", "swift", "swiftui", "python", "java", "javascript",
    "react", "github", "excel", "word", "english", "maths", "math", "physics", "chemistry", "biology",
    "history", "the", "my", "and", "for", "with", "a", "an", "i", "ai", "api", "ui", "jee", "neet", "sat",
]

/// The project names in a task: capitalised words that aren't the task's first word or a common
/// name, e.g. "Deadbolt" in "build and test the Deadbolt Mac app".
public func taskProjectNames(_ task: String) -> [String] {
    let words = task.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init)
    return words.dropFirst().filter { w in
        w.count >= 3 && w.first?.isUppercase == true && !commonNames.contains(w.lowercased())
    }
}

/// The task's project name if `text` mentions it as a whole word (any case), else nil.
public func taskNameMentioned(task: String, in text: String) -> String? {
    let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init))
    return taskProjectNames(task).first { words.contains($0.lowercased()) }
}
