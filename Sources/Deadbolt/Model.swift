import AppKit
import DeadboltCore
import DeadboltJudge
import SwiftUI

/// An app picked for blocking: bundle identifier when known, otherwise its name.
struct AppItem: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String
    var name: String
}

/// A named, reusable set of things to block ("Distractions", "Deep work"…).
struct BlockSet: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var apps: [AppItem] = []
    var sites: [String] = []
    var keywords: [String] = []
    var lockdown = false
    /// Task mode: what this block is for. Optional (and missing in blocks saved before it existed).
    var task: String?

    var hasTask: Bool { !(task ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isEmpty: Bool { apps.isEmpty && sites.isEmpty && keywords.isEmpty && !hasTask }

    var blocklist: Blocklist {
        Blocklist(apps: apps.map(\.key) + (lockdown ? lockdownApps : []), sites: sites, keywords: keywords,
                  task: hasTask ? task : nil).normalized()
    }

    var summary: String {
        var parts = [plural(apps.count, "app"), plural(sites.count, "site"), plural(keywords.count, "word")]
        if hasTask { parts.insert("Task mode", at: 0) }
        if lockdown { parts.append("Lockdown") }
        return parts.joined(separator: " · ")
    }

    /// Short preview of what's inside, for cards.
    var preview: [String] { (hasTask ? ["Task: \(task!)"] : []) + apps.map(\.name) + sites + keywords.map { "“\($0)”" } }
}

/// Format used by versions before blocks existed ("saved lists").
private struct LegacySavedList: Codable {
    var name: String
    var apps: [AppItem]
    var sites: [String]
    var keywords: [String]
    var lockdown: Bool
}

func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

enum Page: String, CaseIterable, Identifiable {
    case dashboard, blocks, statistics, settings
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .blocks: "lock.shield"
        case .statistics: "chart.bar.xaxis"
        case .settings: "gearshape"
        }
    }
}

@MainActor
final class Model: ObservableObject {
    // Live state from the helper.
    @Published var state: BlockState?
    @Published var helperInstalled = false
    @Published var agentRunning = false
    @Published var deniedBrowsers: [String] = []
    /// Why Task mode can't check everything right now (from the agent).
    @Published var taskProblems: [String] = []
    /// Why the on-device model can't be used here, or nil.
    @Published var modelProblem: String? = Judge.unavailableReason
    @Published var history = History()
    @Published var webHistory = History()

    // The user's blocks and start preferences.
    @Published var blocks: [BlockSet] = [] { didSet { if !loading { saveBlocks() } } }
    @Published var hours = 1 { didSet { savePrefs() } }
    @Published var minutes = 0 { didSet { savePrefs() } }
    @Published var passwordMode = false { didSet { savePrefs() } }

    // UI state.
    @Published var page: Page = .dashboard
    @Published var editing: BlockSet?
    @Published var editingIsNew = false
    @Published var starting: BlockSet?
    @Published var error: String?
    @Published var unlockMessage: String?

    private var timer: Timer?
    private var loading = true
    private var ticks = 0

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "blocks"), let v = try? JSONDecoder().decode([BlockSet].self, from: data) {
            blocks = v
        } else {
            blocks = Model.migrateFromSavedLists(d)
        }
        if d.object(forKey: "hours") != nil {
            hours = d.integer(forKey: "hours")
            minutes = d.integer(forKey: "minutes")
        }
        passwordMode = d.bool(forKey: "passwordMode")
        // `-page statistics` on the command line opens that page (handy for screenshots).
        if let p = d.string(forKey: "page"), let pg = Page(rawValue: p) { page = pg }
        if let sheet = d.string(forKey: "sheet"), let first = blocks.first {
            if sheet == "editor" { edit(first) } else if sheet == "start" { starting = first }
        }
        loading = false
        saveBlocks()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Turns the old "saved lists" (and any loose picks) into blocks, once.
    private static func migrateFromSavedLists(_ d: UserDefaults) -> [BlockSet] {
        var out: [BlockSet] = []
        if let data = d.data(forKey: "saved"), let lists = try? JSONDecoder().decode([LegacySavedList].self, from: data) {
            out = lists.map { BlockSet(name: $0.name, apps: $0.apps, sites: $0.sites, keywords: $0.keywords, lockdown: $0.lockdown) }
        }
        let apps = (d.data(forKey: "apps")).flatMap { try? JSONDecoder().decode([AppItem].self, from: $0) } ?? []
        let sites = d.stringArray(forKey: "sites") ?? []
        let words = d.stringArray(forKey: "keywords") ?? []
        let loose = BlockSet(name: "My block", apps: apps, sites: sites, keywords: words, lockdown: d.bool(forKey: "lockdown"))
        if !loose.isEmpty && !out.contains(where: { Set($0.apps) == Set(apps) && Set($0.sites) == Set(sites) && Set($0.keywords) == Set(words) }) {
            out.append(loose)
        }
        return out
    }

    private func saveBlocks() {
        UserDefaults.standard.set(try? JSONEncoder().encode(blocks), forKey: "blocks")
    }

    private func savePrefs() {
        guard !loading else { return }
        let d = UserDefaults.standard
        d.set(hours, forKey: "hours")
        d.set(minutes, forKey: "minutes")
        d.set(passwordMode, forKey: "passwordMode")
    }

    // MARK: Live state

    func refresh() {
        helperInstalled = FileManager.default.fileExists(atPath: Paths.inboxDir)
        state = BlockState.load()
        agentRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.deadbolt.agent" }
        let statusURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Deadbolt/agent-status.json")
        if let data = try? Data(contentsOf: statusURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            deniedBrowsers = obj["deniedBrowsers"] as? [String] ?? []
            taskProblems = obj["taskProblems"] as? [String] ?? []
        }
        if ticks % 10 == 0 { modelProblem = Judge.unavailableReason }
        if ticks % 5 == 0 {
            history = History.load(Paths.historyFile)
            webHistory = History.load(Paths.webHistoryFile)
        }
        ticks += 1
    }

    var isActive: Bool { state?.active == true }
    /// The daemon writes state every second; stale means it isn't running.
    var helperResponding: Bool { state.map { Date().timeIntervalSince($0.updatedAt) < 5 } ?? false }
    var durationSeconds: Double { Double(hours * 3600 + minutes * 60) }

    /// Sessions with the running one's time kept live.
    var sessions: [Session] {
        var s = history.sessions
        if let st = state, st.active, let i = s.indices.last, s[i].end == nil {
            s[i].seconds = max(s[i].seconds, st.lockedSeconds)
        }
        return s
    }

    // MARK: Blocks

    func newBlock() {
        editing = BlockSet(name: "")
        editingIsNew = true
    }

    func edit(_ block: BlockSet) {
        editing = block
        editingIsNew = false
    }

    func save(_ block: BlockSet) {
        if let i = blocks.firstIndex(where: { $0.id == block.id }) { blocks[i] = block } else { blocks.append(block) }
    }

    /// A block can't be deleted while it's the one running.
    func delete(_ block: BlockSet) {
        guard !isRunning(block) else { return }
        blocks.removeAll { $0.id == block.id }
    }

    func duplicate(_ block: BlockSet) {
        var copy = block
        copy.id = UUID()
        copy.name = uniqueName(block.name + " copy")
        if let i = blocks.firstIndex(where: { $0.id == block.id }) { blocks.insert(copy, at: i + 1) } else { blocks.append(copy) }
    }

    func uniqueName(_ base: String) -> String {
        var name = base, n = 2
        while blocks.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    func isRunning(_ block: BlockSet) -> Bool { isActive && state?.blockName == block.name }

    // MARK: Requests to the helper

    func send(_ request: BlockRequest) {
        do {
            try request.submit()
            error = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.refresh() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func start(_ block: BlockSet) {
        send(BlockRequest(action: .start, durationSeconds: durationSeconds, blocklist: block.blocklist, name: block.name))
        page = .dashboard
    }

    func startPassword(_ block: BlockSet, password: String) {
        send(BlockRequest(action: .start, blocklist: block.blocklist, mode: .password, password: password, name: block.name))
        page = .dashboard
    }

    func extend(by seconds: Double) { send(BlockRequest(action: .extend, durationSeconds: seconds)) }
    func addToRunning(_ list: Blocklist) { send(BlockRequest(action: .add, blocklist: list)) }

    func unlock(_ password: String) {
        let before = state?.failedAttempts ?? 0
        unlockMessage = nil
        send(BlockRequest(action: .unlock, password: password))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let s = self.state, s.active, s.failedAttempts > before else { return }
            self.unlockMessage = s.retryWaitSeconds > 0
                ? "Wrong password. Next try in \(formatDuration(s.retryWaitSeconds))."
                : "Wrong password."
        }
    }

    // MARK: Task mode

    /// Asks the on-device model which installed apps and common distracting sites to
    /// block for this task. Returns only new items; the user reviews them before saving.
    func suggestBlocks(for task: String, existing: BlockSet) async throws -> (apps: [AppItem], sites: [String]) {
        let installed = Model.installedApps().filter { app in !existing.apps.contains(where: { $0.key == app.key }) }
        let appNames = try await Judge.pickDistractions(task: task, items: installed.map(\.name), what: "Apps on this Mac")
        let apps = installed.filter { appNames.contains($0.name) }
        let candidates = commonDistractingSites.filter { !existing.sites.contains($0) }
        let sites = try await Judge.pickDistractions(task: task, items: candidates, what: "Websites")
        return (apps, sites)
    }

    /// Apps in /Applications and ~/Applications, minus Apple's own and Deadbolt.
    static func installedApps() -> [AppItem] {
        let fm = FileManager.default
        let dirs = ["/Applications", fm.homeDirectoryForCurrentUser.path + "/Applications"]
        var out: [AppItem] = []
        var seen = Set<String>()
        for dir in dirs {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
                let id = Bundle(url: url)?.bundleIdentifier ?? ""
                if id.hasPrefix("com.apple.") || id.hasPrefix("com.deadbolt.") { continue }
                let display = String(name.dropLast(4))
                let key = id.isEmpty ? display : id
                if seen.insert(key).inserted { out.append(AppItem(key: key, name: display)) }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Helpers

    func pickApps() -> [AppItem] {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Block"
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map { url in
            let bundle = Bundle(url: url)
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return AppItem(key: bundle?.bundleIdentifier ?? name, name: name)
        }
    }

    static func displayName(forAppKey key: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return key
    }

    static func icon(forAppKey key: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
