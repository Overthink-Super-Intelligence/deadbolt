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
    if t.hasPrefix("http://") || t.hasPrefix("https://") { return true }
    // While a page loads, Safari shows its address as the title ("youtube.com/watch?v=…").
    // Judged as is, a lecture became "This is about YouTube video" and was blocked.
    return !t.contains(" ") && (t.contains("/") || t.contains("?") || t.hasPrefix("www."))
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

// MARK: - Installed apps (for suggesting what to block)

public struct InstalledApp: Sendable {
    public let key: String      // bundle ID, or the name if it has none
    public let name: String
    public let category: String? // e.g. "games", "social-networking", from its Info.plist
    /// How the model sees it, e.g. "Discord (social networking app)".
    public var described: String {
        guard let category else { return name }
        return "\(name) (\(category.replacingOccurrences(of: "-", with: " ")) app)"
    }
}

/// Apps in /Applications and ~/Applications, minus Apple's own and Deadbolt.
public func installedApps() -> [InstalledApp] {
    let fm = FileManager.default
    var out: [InstalledApp] = []
    var seen = Set<String>()
    for dir in ["/Applications", fm.homeDirectoryForCurrentUser.path + "/Applications"] {
        for file in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".app") {
            let bundle = Bundle(url: URL(fileURLWithPath: dir).appendingPathComponent(file))
            let id = bundle?.bundleIdentifier ?? ""
            if id.hasPrefix("com.apple.") || id.hasPrefix("com.deadbolt.") { continue }
            let name = String(file.dropLast(4))
            let category = (bundle?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String)?
                .replacingOccurrences(of: "public.app-category.", with: "")
            let key = id.isEmpty ? name : id
            if seen.insert(key).inserted { out.append(InstalledApp(key: key, name: name, category: category)) }
        }
    }
    return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

/// App Store categories that are distractions in a focus block. "music" and "video" are left
/// out: they also hold Audacity, Zoom and DaVinci Resolve.
private let distractingCategories: Set<String> = ["games", "social-networking", "entertainment", "sports"]

/// Games and chat apps that often don't declare a category, matched by name.
private let distractingAppNames = [
    "steam", "epic games", "osu!", "poker", "minecraft", "sklauncher", "tlauncher", "prism launcher",
    "battle.net", "riot client", "league of legends", "roblox", "discord", "whatsapp", "telegram",
    "messenger", "netflix", "prime video", "disney+", "twitch", "tiktok", "instagram",
]

/// Whether an app is a known kind of distraction (a game, social or chat app, streaming).
public func isLikelyDistraction(_ app: InstalledApp) -> Bool {
    if let c = app.category, distractingCategories.contains(c) || c.hasSuffix("-games") { return true }
    let n = app.name.lowercased()
    return distractingAppNames.contains { n.contains($0) }
}

/// Whether the task itself names this app or site, so it shouldn't be suggested for blocking:
/// "practise chess openings" keeps chess.com and lichess.org. (The on-device model was no good at
/// this: from a bare "netflix.com" it judged Netflix fine for an electronics exam.)
public func taskNeeds(_ item: String, task: String) -> Bool {
    let stop: Set<String> = ["study", "with", "from", "this", "that", "into", "about", "work", "learn", "make",
                             "build", "write", "watch", "play", "practise", "practice", "my", "the", "and", "for"]
    let words = task.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        .filter { $0.count >= 4 && !stop.contains($0) }
    let name = item.lowercased()
    let stem = String(name.split(separator: ".").first ?? Substring(name))  // "netflix" from "netflix.com"
    return words.contains { name.contains($0) || ($0.contains(stem) && stem.count >= 4) }
}

/// What "Suggest apps and sites to block" picks: installed apps that are known distractions, and
/// the common distracting sites, minus anything the task names.
public func suggestedBlocks(task: String, apps: [InstalledApp], sites: [String]) -> (apps: [InstalledApp], sites: [String]) {
    (apps.filter { isLikelyDistraction($0) && !taskNeeds($0.name, task: task) },
     sites.filter { !taskNeeds($0, task: task) })
}

/// Sites "Suggest apps and sites to block" offers.
public let commonDistractingSites: [String] = [
    "netflix.com", "primevideo.com", "disneyplus.com", "hulu.com", "max.com", "twitch.tv", "kick.com",
    "tiktok.com", "instagram.com", "facebook.com", "x.com", "reddit.com", "9gag.com", "tumblr.com",
    "pinterest.com", "snapchat.com", "discord.com", "amazon.com", "ebay.com", "aliexpress.com",
    "espn.com", "bleacherreport.com", "steampowered.com", "store.epicgames.com", "roblox.com",
    "chess.com", "lichess.org", "poki.com", "crazygames.com", "buzzfeed.com", "dailymail.co.uk",
]
