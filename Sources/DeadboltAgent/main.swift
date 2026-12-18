// DeadboltAgent: runs in the logged-in user's session (LaunchAgent).
//
// During a block it reads every open tab in supported browsers once a second
// and sends any tab whose URL contains a blocked word or site to the block
// page. If it isn't allowed to look at a browser's tabs (Automation permission
// denied) it closes that browser instead: there's no way to opt out of being
// watched while a block is running.
//
// The root daemon restarts this agent if it's quit, and closes all browsers
// while it isn't running.
//
// Task mode: each video, page and AI chat conversation is also checked against
// the task by the on-device model (TaskChecker), and prompts typed into AI chats
// are checked before they're sent (PromptGate). If either check can't run, the
// things it would have checked are blocked instead.

import AppKit
import Foundation
import DeadboltCore
import DeadboltJudge

setvbuf(stdout, nil, _IOLBF, 0)

struct Browser {
    let bundleID: String
    let name: String
}

let browsers: [Browser] = [
    Browser(bundleID: "com.apple.Safari", name: "Safari"),
    Browser(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview"),
    Browser(bundleID: "com.google.Chrome", name: "Google Chrome"),
    Browser(bundleID: "com.google.Chrome.beta", name: "Google Chrome Beta"),
    Browser(bundleID: "com.google.Chrome.canary", name: "Google Chrome Canary"),
    Browser(bundleID: "org.chromium.Chromium", name: "Chromium"),
    Browser(bundleID: "com.brave.Browser", name: "Brave"),
    Browser(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
    Browser(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"),
    Browser(bundleID: "company.thebrowser.Browser", name: "Arc"),
]

let blockURLPrefix = URL(fileURLWithPath: Paths.blockPage).absoluteString.lowercased()
let checker = TaskChecker()
let gate = PromptGate()

// MARK: - Status file the app reads to show permission problems

struct AgentStatus: Codable {
    var updatedAt = Date()
    var deniedBrowsers: [String] = []
    var lastBlocked: String?
    /// Task mode problems for the app to show ("Accessibility permission needed"…).
    var taskProblems: [String] = []
}

var status = AgentStatus()
let statusDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Deadbolt")
let statusURL = statusDir.appendingPathComponent("agent-status.json")

func writeStatus() {
    status.updatedAt = Date()
    try? FileManager.default.createDirectory(at: statusDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder.deadbolt.encode(status) { try? data.write(to: statusURL, options: .atomic) }
}

// MARK: - AppleScript

enum ScriptResult { case ok(NSAppleEventDescriptor), denied, failed(String) }

func runScript(_ source: String) -> ScriptResult {
    guard let script = NSAppleScript(source: source) else { return .failed("compile") }
    var error: NSDictionary?
    let result = script.executeAndReturnError(&error)
    if let error {
        let code = error[NSAppleScript.errorNumber] as? Int ?? 0
        // -1743: user denied Automation. -1744: would need to ask but can't.
        if code == -1743 || code == -1744 { return .denied }
        return .failed("\(code) \(error[NSAppleScript.errorMessage] ?? "")")
    }
    return .ok(result)
}

func escape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
}

struct Tab { let window: Int; let tab: Int; let url: String; let title: String }

/// Every tab's position, URL and title.
func listTabs(_ b: Browser) -> Result<[Tab], Error>? {
    // Safari calls a tab's title `name`; Chromium browsers call it `title`.
    let titleProp = b.bundleID.hasPrefix("com.apple.Safari") ? "name" : "title"
    let src = """
    with timeout of 4 seconds
    tell application id "\(b.bundleID)"
        set out to {}
        repeat with w from 1 to (count of windows)
            try
                set urls to URL of every tab of window w
                set titles to {}
                try
                    set titles to \(titleProp) of every tab of window w
                end try
                repeat with t from 1 to (count of urls)
                    try
                        set ttl to ""
                        try
                            set ttl to (item t of titles) as string
                        end try
                        set end of out to ((w as string) & "|" & (t as string) & "|" & (item t of urls) & (character id 9) & ttl)
                    end try
                end repeat
            end try
        end repeat
        return out
    end tell
    end timeout
    """
    switch runScript(src) {
    case .denied: return nil
    case .failed(let msg): return .failure(NSError(domain: "script", code: 0, userInfo: [NSLocalizedDescriptionKey: msg]))
    case .ok(let desc):
        var tabs: [Tab] = []
        let n = desc.numberOfItems
        if n > 0 {
            for i in 1...n {
                guard let s = desc.atIndex(i)?.stringValue else { continue }
                let parts = s.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3, let w = Int(parts[0]), let t = Int(parts[1]) else { continue }
                let rest = parts[2].split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                tabs.append(Tab(window: w, tab: t, url: String(rest[0]), title: rest.count > 1 ? String(rest[1]) : ""))
            }
        }
        return .success(tabs)
    }
}

func redirect(_ b: Browser, window w: Int, tab t: Int, reason: String? = nil) -> Bool {
    let blockURL = blockPageURL(reason: reason)
    let src = """
    with timeout of 4 seconds
    tell application id "\(b.bundleID)"
        try
            set URL of tab \(t) of window \(w) to "\(escape(blockURL))"
        on error
            close tab \(t) of window \(w)
        end try
    end tell
    end timeout
    """
    if case .ok = runScript(src) { return true }
    return false
}

// MARK: - Task mode

/// Per tab: its URL and title, and the real title of the page it showed before.
struct SeenTab { var url: String; var title: String; var previousTitle: String }
var seenTabs: [String: SeenTab] = [:]

/// Right after a tab moves to a new page, its title can still be the old page's for a while
/// (Safari goes old title, address, old title again, then the new one). Judging then would
/// pin the old page's verdict on the new page, so wait while the title is the previous page's.
func isStaleTitle(_ tab: Tab, browser: String) -> Bool {
    let slot = "\(browser) \(tab.window) \(tab.tab)"
    var seen = seenTabs[slot] ?? SeenTab(url: tab.url, title: tab.title, previousTitle: "")
    if seen.url != tab.url {
        let last = isPlaceholderTitle(seen.title) ? seen.previousTitle : seen.title
        seen = SeenTab(url: tab.url, title: tab.title, previousTitle: last)
    } else {
        seen.title = tab.title
    }
    seenTabs[slot] = seen
    return !tab.title.isEmpty && tab.title == seen.previousTitle
}

/// Why this tab should be blocked for not fitting the task, or nil (allowed, or not judged yet).
func offTaskReason(_ tab: Tab, task: String) -> String? {
    let target = taskTarget(forURL: tab.url, blockPagePrefix: blockURLPrefix)
    let title = cleanTitle(tab.title)
    let modelDown = checker.modelProblem != nil
    switch target {
    case .skip:
        return nil
    case .alwaysOffTask(let what):
        return "Off-task: \(what) are blocked in Task mode."
            .replacingOccurrences(of: "feed are", with: "feed is")
    case .aiChat(let domain):
        // An AI chat can only stay open while its prompts are being checked.
        if (!gate.isWorking && !inPermissionGrace()) || modelDown {
            return "AI chats are blocked: prompts can't be checked right now (\(gateProblem() ?? "model unavailable"))."
        }
        guard !isPlaceholderTitle(tab.title), let key = target.cacheKey(title: title),
              let v = checker.verdict(key: key, kind: .chatTitle, content: "\(title) (on \(domain))"), !v.allowed else { return nil }
        return "Off-task conversation: “\(title)”. \(v.reason)"
    case .video:
        if modelDown { return "Videos are blocked: they can't be checked against your task (\(checker.modelProblem ?? ""))." }
        guard !isPlaceholderTitle(tab.title), let key = target.cacheKey(title: title),
              let v = checker.verdict(key: key, kind: .video, content: "“\(title)”"), !v.allowed else { return nil }
        return "Off-task video: “\(title)”. \(v.reason)"
    case .page(let key):
        guard !modelDown, !isPlaceholderTitle(tab.title), let k = target.cacheKey(title: title),
              let v = checker.verdict(key: k, kind: .page, content: "“\(title)” at \(key)"), !v.allowed else { return nil }
        return "Off-task page: “\(title)”. \(v.reason)"
    case .domain(let d):
        // A site is judged once, by its name and its first page's title. It waits for a real
        // title: with only "netflix.com" to go on, the model let Netflix through.
        guard !modelDown, !isPlaceholderTitle(tab.title), let k = target.cacheKey(title: title),
              let v = checker.verdict(key: k, kind: .site, content: "\(d) (page title: “\(title)”)"),
              !v.allowed else { return nil }
        return "Off-task site: \(d). \(v.reason)"
    }
}

func gateProblem() -> String? {
    if !AXIsProcessTrusted() { return "DeadboltAgent needs the Accessibility permission" }
    if !gate.isWorking { return "the prompt checker isn't running" }
    return nil
}

/// Closes AI chat apps whose prompts can't be checked.
/// When Task mode started (nil when it isn't running). AI chats get a grace period after
/// this to grant Accessibility, instead of being closed before the dialog can be answered.
var taskStartedAt: Date?
let permissionGraceSeconds: Double = 60
var warnedAboutPermission = false

func inPermissionGrace() -> Bool {
    guard let t = taskStartedAt else { return false }
    return Date().timeIntervalSince(t) < permissionGraceSeconds
}

func enforceAIApps(running: [NSRunningApplication]) {
    let gateDown = !gate.isWorking
    guard gateDown || checker.modelProblem != nil else { return }
    if gateDown && checker.modelProblem == nil && inPermissionGrace() {
        if !warnedAboutPermission {
            warnedAboutPermission = true
            let secs = Int(permissionGraceSeconds)
            DispatchQueue.main.async { HUD.shared.show("Task mode checks AI chat prompts before they're sent. Allow DeadboltAgent under Accessibility "
                            + "in the dialog (or System Settings → Privacy & Security). Otherwise AI chat apps close in "
                            + "\(secs) seconds.", seconds: 12, alert: true) }
        }
        return
    }
    let ids = Set(aiChatApps.map { $0.lowercased() })
    for app in running where ids.contains(app.bundleIdentifier?.lowercased() ?? "") && !app.isTerminated {
        app.forceTerminate()
        print("closed \(app.localizedName ?? "AI app"): prompts can't be checked")
        DispatchQueue.main.async {
            HUD.shared.show("\(app.localizedName ?? "That app") was closed: Task mode can't check its prompts (\(gateProblem() ?? checker.modelProblem ?? "")).", alert: true)
        }
    }
}

// MARK: - Loop

var lastWasTask = false

func tick() {
    let state = BlockState.load()
    let active = state?.active == true
    let list = state?.blocklist ?? Blocklist()
    let task = active && list.hasTask ? list.task : nil
    checker.update(task: task)
    gate.update(task: task, modelOK: checker.modelProblem == nil)

    guard let state, active, list.needsBrowserAgent else {
        if !status.deniedBrowsers.isEmpty || !status.taskProblems.isEmpty {
            status.deniedBrowsers = []; status.taskProblems = []; writeStatus()
        }
        lastWasTask = false
        return
    }
    let running = NSWorkspace.shared.runningApplications
    if task != nil {
        if !lastWasTask {
            taskStartedAt = Date()
            warnedAboutPermission = false
            gate.askForPermissionIfNeeded()
        }
        if let front = NSWorkspace.shared.frontmostApplication { gate.enableWebAccessibility(for: front) }
        enforceAIApps(running: running)
    }
    lastWasTask = task != nil
    if task == nil { taskStartedAt = nil }
    let problems = [gateProblem(), checker.modelProblem].compactMap { $0 }
    let taskProblems = task == nil ? [] : problems

    var denied: [String] = []
    for b in browsers {
        guard let app = running.first(where: { $0.bundleIdentifier == b.bundleID && !$0.isTerminated }) else { continue }
        guard let result = listTabs(b) else {
            // Not allowed to watch it, so it can't stay open.
            denied.append(b.name)
            app.forceTerminate()
            print("closed \(b.name): Automation permission denied")
            continue
        }
        guard case .success(let tabs) = result else { continue }
        // Redirect from the highest index down so earlier indices stay valid if a tab closes.
        for tab in tabs.reversed() {
            var why = state.blocklist.blockReason(forURL: tab.url, ignoringPrefix: blockURLPrefix)
            var pageReason: String? = nil
            var counted = why.map { $0.hasPrefix("site ") ? String($0.dropFirst(5)) : $0.replacingOccurrences(of: "word ", with: "") }
            if why == nil, let task, !isStaleTitle(tab, browser: b.name), let off = offTaskReason(tab, task: task) {
                why = "off-task"
                pageReason = off
                counted = "off-task: " + (URL(string: tab.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? "page")
            }
            guard let why else { continue }
            if redirect(b, window: tab.window, tab: tab.tab, reason: pageReason) {
                status.lastBlocked = "\(b.name): \(pageReason ?? why)"
                var web = History.load(Paths.webHistoryFile)
                web.count(counted ?? why)
                web.prune()
                web.save(to: Paths.webHistoryFile)
                print("blocked tab in \(b.name) (\(pageReason ?? why))")
            } else {
                app.forceTerminate()
                print("closed \(b.name): couldn't redirect a blocked tab")
                break
            }
        }
    }
    if denied != status.deniedBrowsers || status.lastBlocked != nil || taskProblems != status.taskProblems {
        status.deniedBrowsers = denied
        status.taskProblems = taskProblems
        writeStatus()
        status.lastBlocked = nil
    }
}

let app = NSApplication.shared
// .accessory (not .prohibited) so it can show the Task mode notice; still no Dock icon.
app.setActivationPolicy(.accessory)
let timer = Timer(timeInterval: 1.0, repeats: true) { _ in tick() }
RunLoop.main.add(timer, forMode: .common)
print("DeadboltAgent running")
app.run()
