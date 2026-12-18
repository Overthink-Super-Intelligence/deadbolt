import Foundation

public enum Paths {
    /// `DEADBOLT_ROOT` is for testing only. The real daemon is started by launchd from a
    /// root-owned plist, so its environment can't be changed without admin rights.
    public static let supportDir = ProcessInfo.processInfo.environment["DEADBOLT_ROOT"]
        ?? "/Library/Application Support/Deadbolt"
    /// Root-owned, world-readable. Written only by the daemon.
    public static let stateFile = supportDir + "/state.json"
    /// Drop box (mode 1733): anyone may drop a request in, only root can list/read/delete.
    public static let inboxDir = supportDir + "/inbox"
    public static let blockPage = supportDir + "/blocked.html"
    /// World-readable: past sessions and how often each app was blocked. Written by the daemon.
    public static let historyFile = supportDir + "/history.json"
    /// Per-user: how often each site/word was blocked in a browser. Written by the agent.
    public static var webHistoryFile: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Deadbolt/web-history.json"
    }
    /// Root-only (0600): the password hash for a password block.
    public static let secretFile = supportDir + "/secret.json"
    public static let agentBundle = supportDir + "/DeadboltAgent.app"
    public static let agentExecutable = agentBundle + "/Contents/MacOS/DeadboltAgent"
    public static let daemonLabel = "com.deadbolt.daemon"
    public static let agentLabel = "com.deadbolt.agent"
    public static let agentPlist = "/Library/LaunchAgents/com.deadbolt.agent.plist"
    public static let daemonPlist = "/Library/LaunchDaemons/com.deadbolt.daemon.plist"
}

/// What gets blocked. Everything is normalised to lowercase.
public struct Blocklist: Codable, Equatable {
    /// Bundle identifiers (e.g. "com.hnc.Discord") or app names (e.g. "Discord").
    public var apps: [String]
    /// Domains (e.g. "youtube.com"). Subdomains are blocked too.
    public var sites: [String]
    /// Words/phrases. Any browser URL containing one (search queries included) is blocked.
    public var keywords: [String]
    /// Task mode: what the user said they're working on ("study for my physics exams").
    /// While set, the browser agent asks the on-device model whether each video, page and
    /// AI chat prompt fits it, and blocks the ones that don't. Missing in older files.
    public var task: String?

    public init(apps: [String] = [], sites: [String] = [], keywords: [String] = [], task: String? = nil) {
        self.apps = apps
        self.sites = sites
        self.keywords = keywords
        self.task = task
    }

    public var hasTask: Bool { !(task ?? "").isEmpty }
    public var isEmpty: Bool { apps.isEmpty && sites.isEmpty && keywords.isEmpty && !hasTask }
    /// Whether the browser agent has to watch tabs for this list.
    public var needsBrowserAgent: Bool { !keywords.isEmpty || !sites.isEmpty || hasTask }

    /// Union, used when a running session is extended. Nothing is ever removed, and a
    /// running block's task is never replaced (a new task could be a looser one).
    public func merged(with other: Blocklist) -> Blocklist {
        func union(_ a: [String], _ b: [String]) -> [String] {
            var seen = Set<String>()
            return (a + b).filter { seen.insert($0).inserted }
        }
        return Blocklist(apps: union(apps, other.apps),
                         sites: union(sites, other.sites),
                         keywords: union(keywords, other.keywords),
                         task: hasTask ? task : other.task)
    }

    public func normalized() -> Blocklist {
        func clean(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .filter { seen.insert($0.lowercased()).inserted }
        }
        let sites = clean(self.sites).compactMap(Blocklist.normalizeDomain)
        let t = (task ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Blocklist(apps: clean(apps), sites: clean(sites), keywords: clean(keywords).map { $0.lowercased() },
                         task: t.isEmpty ? nil : String(t.prefix(maxTaskLength)))
    }

    /// "https://www.YouTube.com/watch?v=1" -> "youtube.com"
    public static func normalizeDomain(_ raw: String) -> String? {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<slash]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard !s.isEmpty, s.contains("."), s.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return s
    }
}

public enum BlockMode: String, Codable {
    /// Ends when the countdown reaches zero.
    case timer
    /// Ends only when the password set at the start is entered.
    case password
}

/// Written by the daemon once per second. World-readable, so it never holds the password hash.
public struct BlockState: Codable {
    public var active: Bool
    public var mode: BlockMode
    /// Timer mode: seconds left. Counted down with a monotonic clock, so changing the
    /// system date does nothing, and saved every tick, so rebooting resumes it.
    public var remainingSeconds: Double
    public var totalSeconds: Double
    /// How long this block has been running (both modes).
    public var lockedSeconds: Double
    public var startedAt: Date?
    public var blocklist: Blocklist
    /// Name of the saved block that was started, if any.
    public var blockName: String?
    /// Password mode: wrong guesses so far, and when the next guess is allowed
    /// (measured on `lockedSeconds`, so the clock can't be wound forward to skip it).
    public var failedAttempts: Int
    public var retryAtLockedSeconds: Double
    public var updatedAt: Date
    public var log: [String]

    public init() {
        active = false
        mode = .timer
        remainingSeconds = 0
        totalSeconds = 0
        lockedSeconds = 0
        startedAt = nil
        blocklist = Blocklist()
        blockName = nil
        failedAttempts = 0
        retryAtLockedSeconds = 0
        updatedAt = Date()
        log = []
    }

    // Tolerates state files written by older versions (missing keys get defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        mode = try c.decodeIfPresent(BlockMode.self, forKey: .mode) ?? .timer
        remainingSeconds = try c.decodeIfPresent(Double.self, forKey: .remainingSeconds) ?? 0
        totalSeconds = try c.decodeIfPresent(Double.self, forKey: .totalSeconds) ?? 0
        lockedSeconds = try c.decodeIfPresent(Double.self, forKey: .lockedSeconds) ?? 0
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        blocklist = try c.decodeIfPresent(Blocklist.self, forKey: .blocklist) ?? Blocklist()
        blockName = try c.decodeIfPresent(String.self, forKey: .blockName)
        failedAttempts = try c.decodeIfPresent(Int.self, forKey: .failedAttempts) ?? 0
        retryAtLockedSeconds = try c.decodeIfPresent(Double.self, forKey: .retryAtLockedSeconds) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        log = try c.decodeIfPresent([String].self, forKey: .log) ?? []
    }

    /// Share of the block still to go, for the dial. Password blocks show a full dial.
    public var fractionLeft: Double {
        if mode == .password { return 1 }
        return totalSeconds > 0 ? max(0, min(1, remainingSeconds / totalSeconds)) : 0
    }

    /// Seconds until another password guess is allowed (0 = now).
    public var retryWaitSeconds: Double { max(0, retryAtLockedSeconds - lockedSeconds) }

    public static func load(from path: String = Paths.stateFile) -> BlockState? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder.deadbolt.decode(BlockState.self, from: data)
    }
}

/// Dropped into the inbox by the app or CLI. The daemon only ever accepts
/// requests that make a block *stronger* (start, extend, add items) — plus, for a
/// password block, `unlock` with the right password. There is no "stop".
public struct BlockRequest: Codable {
    public enum Action: String, Codable { case start, extend, add, unlock }
    public var action: Action
    public var durationSeconds: Double
    public var blocklist: Blocklist
    /// For `start`: `.password` starts a block that lasts until `password` is entered.
    public var mode: BlockMode?
    /// For a password `start`, or `unlock`. Read once by the daemon and deleted;
    /// only a salted PBKDF2 hash is kept, in a root-only file.
    public var password: String?
    /// For `start`: the saved block's name, shown on the dashboard and in history.
    public var name: String?

    public init(action: Action, durationSeconds: Double = 0, blocklist: Blocklist = Blocklist(),
                mode: BlockMode? = nil, password: String? = nil, name: String? = nil) {
        self.name = name
        self.action = action
        self.durationSeconds = durationSeconds
        self.blocklist = blocklist
        self.mode = mode
        self.password = password
    }

    /// Submit to the daemon. Throws if the helper isn't installed.
    public func submit() throws {
        let dir = Paths.inboxDir
        guard FileManager.default.fileExists(atPath: dir) else {
            throw NSError(domain: "Deadbolt", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "The Deadbolt helper isn't installed. Run ./install.sh from the project folder."])
        }
        let data = try JSONEncoder.deadbolt.encode(self)
        let path = "\(dir)/\(UUID().uuidString).json"
        // 0600: only you (and root) can read it, since it may carry a password.
        guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw NSError(domain: "Deadbolt", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Couldn't write the request to \(dir)."])
        }
    }
}

public let minPasswordLength = 4
public let maxTaskLength = 300

/// Apps that let you undo a block from the inside (terminals, Activity Monitor,
/// script runners). Adding these is what "Lockdown" does.
public let lockdownApps: [String] = [
    "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
    "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    "com.apple.ActivityMonitor", "com.apple.ScriptEditor2", "com.apple.Automator",
    "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", // Cursor
    "com.apple.Console", "com.apple.DiskUtility",
    // System Settings: its "Allow in the Background" switch can turn the blocker off.
    "com.apple.systempreferences",
]

public func formatDuration(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded(.up)))
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
}

/// Parses "90", "90m", "1h30m", "2h", "45s" into seconds (bare numbers are minutes).
public func parseDuration(_ text: String) -> Double? {
    let t = text.lowercased().replacingOccurrences(of: " ", with: "")
    if let minutes = Double(t) { return minutes * 60 }
    var total = 0.0, number = ""
    for ch in t {
        if ch.isNumber || ch == "." { number.append(ch); continue }
        guard let n = Double(number) else { return nil }
        switch ch {
        case "h": total += n * 3600
        case "m": total += n * 60
        case "s": total += n
        case "d": total += n * 86400
        default: return nil
        }
        number = ""
    }
    guard number.isEmpty, total > 0 else { return nil }
    return total
}

public extension JSONEncoder {
    static var deadbolt: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

public extension JSONDecoder {
    static var deadbolt: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - URL matching (used by the browser agent)

public extension Blocklist {
    /// Lowercase, percent-decode, and turn URL punctuation into spaces so
    /// "q=how+to+cheat" and "/how-to-cheat" both read as "how to cheat".
    static func normalizeForMatch(_ s: String) -> String {
        let decoded = (s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s).lowercased()
        return decoded.map { "-_+.,/=&?#:;!()[]{}\"'".contains($0) ? " " : String($0) }.joined()
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Why this URL should be blocked, or nil if it's allowed.
    func blockReason(forURL url: String, ignoringPrefix: String = "") -> String? {
        let lower = url.lowercased()
        if !ignoringPrefix.isEmpty && lower.hasPrefix(ignoringPrefix) { return nil }
        if let host = URL(string: url)?.host?.lowercased() {
            for site in sites where host == site || host.hasSuffix("." + site) { return "site \(site)" }
        }
        let haystack = " " + Blocklist.normalizeForMatch(url) + " "
        let squashed = haystack.replacingOccurrences(of: " ", with: "")
        for word in keywords {
            let needle = Blocklist.normalizeForMatch(word)
            guard !needle.isEmpty else { continue }
            // Whole words/phrases, so blocking "cat" doesn't block "education".
            if haystack.contains(" " + needle + " ") { return "word \"\(word)\"" }
            // Multi-word phrases also squashed together in a slug ("howtocheat").
            if needle.contains(" "), squashed.contains(needle.replacingOccurrences(of: " ", with: "")) {
                return "word \"\(word)\""
            }
        }
        return nil
    }
}

// MARK: - /etc/hosts section (used by the daemon)

public enum HostsFile {
    public static let beginMarker = "# >>> Deadbolt — managed automatically, edits are reverted >>>"
    public static let endMarker = "# <<< Deadbolt <<<"

    static let aliases: [String: [String]] = [
        "youtube.com": ["youtu.be", "youtube-nocookie.com", "youtubei.googleapis.com"],
        "twitter.com": ["x.com", "t.co"], "x.com": ["twitter.com", "t.co"],
        "reddit.com": ["old.reddit.com", "new.reddit.com", "redd.it"],
        "facebook.com": ["fb.com"], "instagram.com": ["instagr.am"],
        "tiktok.com": ["vm.tiktok.com", "tiktokv.com"], "netflix.com": ["nflxvideo.net"],
    ]

    public static func block(for sites: [String]) -> String {
        guard !sites.isEmpty else { return "" }
        var seen = Set<String>()
        var lines: [String] = []
        for site in sites {
            for base in [site] + (aliases[site] ?? []) {
                for prefix in ["", "www.", "m.", "mobile.", "web.", "api."] where seen.insert(prefix + base).inserted {
                    lines += ["0.0.0.0 \(prefix + base)", ":: \(prefix + base)"]
                }
            }
        }
        return ([beginMarker] + lines + [endMarker]).joined(separator: "\n") + "\n"
    }

    /// The file with Deadbolt's section removed.
    public static func strip(_ text: String) -> String {
        var out: [Substring] = []
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // "MacBlock" is the app's old name; strip its section too.
            if line.hasPrefix("# >>> Deadbolt") || line.hasPrefix("# >>> MacBlock") { inside = true; continue }
            if line.hasPrefix("# <<< Deadbolt") || line.hasPrefix("# <<< MacBlock") { inside = false; continue }
            if !inside { out.append(line) }
        }
        var result = out.joined(separator: "\n")
        while result.hasSuffix("\n\n") { result.removeLast() }
        if !result.hasSuffix("\n") { result += "\n" }
        return result
    }
}


// MARK: - History (for the Statistics page)

public struct Session: Codable, Identifiable, Equatable {
    public var id: Date { start }
    public var start: Date
    /// nil while the block is still running.
    public var end: Date?
    /// Time actually spent blocked (monotonic, excludes time the Mac was off).
    public var seconds: Double
    public var mode: BlockMode
    public var name: String?

    public init(start: Date, end: Date? = nil, seconds: Double = 0, mode: BlockMode, name: String?) {
        self.start = start; self.end = end; self.seconds = seconds; self.mode = mode; self.name = name
    }
}

public struct History: Codable {
    public var sessions: [Session] = []
    /// "2026-11-28" -> item -> times it was blocked that day.
    public var blocked: [String: [String: Int]] = [:]

    public init() {}

    public static func load(_ path: String) -> History {
        guard let data = FileManager.default.contents(atPath: path),
              let h = try? JSONDecoder.deadbolt.decode(History.self, from: data) else { return History() }
        return h
    }

    public func save(to path: String) {
        guard let data = try? JSONEncoder.deadbolt.encode(self) else { return }
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tmp = path + ".tmp"
        FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o644])
        _ = rename(tmp, path)
    }

    public static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    public mutating func count(_ item: String, at date: Date = Date()) {
        blocked[History.dayKey(date), default: [:]][item, default: 0] += 1
    }

    /// Keeps the last 180 days.
    public mutating func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-180 * 86400)
        sessions.removeAll { $0.start < cutoff }
        let cutKey = History.dayKey(cutoff)
        blocked = blocked.filter { $0.key >= cutKey }
    }
}
