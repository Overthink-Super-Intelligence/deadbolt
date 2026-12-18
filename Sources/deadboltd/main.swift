// deadboltd — the root LaunchDaemon that enforces a Deadbolt session.
//
// It is the only thing that can end a block, and it only does so when the
// countdown reaches zero (timer mode) or the right password arrives (password
// mode). Responsibilities, once per second:
//   • read start/extend/add/unlock requests from the inbox (there is no "stop")
//   • count down with a monotonic clock (immune to changing the date)
//   • persist the remaining time (rebooting resumes the block)
//   • SIGKILL any process belonging to a blocked app
//   • keep the blocked sites in /etc/hosts (re-added if someone edits the file)
//   • keep the per-user browser agent running; if it can't run, kill browsers

import CommonCrypto
import Darwin
import Foundation
import DeadboltCore

setvbuf(stdout, nil, _IOLBF, 0)

func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)"
    print(line)
    state.log.append(line)
    if state.log.count > 60 { state.log.removeFirst(state.log.count - 60) }
}

func monotonicSeconds() -> Double {
    // CLOCK_MONOTONIC_RAW keeps counting while the Mac sleeps and cannot be
    // changed by setting the system clock.
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
}

@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

// MARK: - State

var state = BlockState.load() ?? BlockState()
var history = History.load(Paths.historyFile)
var historyTicks = 0

func saveHistory() {
    history.prune()
    history.save(to: Paths.historyFile)
}
let fm = FileManager.default

func saveState() {
    state.updatedAt = Date()
    guard let data = try? JSONEncoder.deadbolt.encode(state) else { return }
    let tmp = Paths.stateFile + ".tmp"
    fm.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o644])
    _ = rename(tmp, Paths.stateFile)
}

func setupDirectories() {
    try? fm.createDirectory(atPath: Paths.supportDir, withIntermediateDirectories: true,
                            attributes: [.posixPermissions: 0o755])
    try? fm.createDirectory(atPath: Paths.inboxDir, withIntermediateDirectories: true, attributes: nil)
    // Drop-box permissions: anyone can create a file, nobody but root can list or remove others'.
    chown(Paths.inboxDir, 0, 0)
    chmod(Paths.inboxDir, 0o1733)
}

// MARK: - Requests

let maxTotalSeconds: Double = 30 * 86400

func processInbox() {
    guard let names = try? fm.contentsOfDirectory(atPath: Paths.inboxDir) else { return }
    for name in names {
        let path = Paths.inboxDir + "/" + name
        defer { try? fm.removeItem(atPath: path) }
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.size] as? Int ?? 0) < 256 * 1024,
              let data = fm.contents(atPath: path),
              let req = try? JSONDecoder.deadbolt.decode(BlockRequest.self, from: data)
        else { continue }
        handle(req)
    }
}

func handle(_ req: BlockRequest) {
    let list = req.blocklist.normalized()
    let duration = min(max(req.durationSeconds, 0), maxTotalSeconds)
    switch req.action {
    case .start:
        if state.active {
            // Already running: never weaken, only strengthen. A password block keeps its password.
            state.blocklist = state.blocklist.merged(with: list)
            if state.mode == .timer {
                state.remainingSeconds = min(max(state.remainingSeconds, duration), maxTotalSeconds)
                state.totalSeconds = max(state.totalSeconds, state.remainingSeconds)
            }
            log("start request while active: merged blocklist")
        } else if req.mode == .password {
            guard let password = req.password, password.count >= minPasswordLength, !list.isEmpty else {
                log("rejected password block (needs a password of \(minPasswordLength)+ characters and something to block)")
                return
            }
            guard storeSecret(password) else { log("rejected password block: couldn't save the password hash"); return }
            begin(mode: .password, duration: 0, list: list, name: req.name)
            log("block started until the password is entered: \(describe(list))")
        } else {
            guard duration >= 60, !list.isEmpty else {
                log("rejected start request (needs ≥1 minute and something to block)")
                return
            }
            begin(mode: .timer, duration: duration, list: list, name: req.name)
            log("block started for \(formatDuration(duration)): \(describe(list))")
        }
    case .extend:
        guard state.active, state.mode == .timer, duration > 0 else { return }
        state.remainingSeconds = min(state.remainingSeconds + duration, maxTotalSeconds)
        state.totalSeconds += duration
        state.blocklist = state.blocklist.merged(with: list)
        log("extended by \(formatDuration(duration))")
    case .add:
        guard state.active else { return }
        state.blocklist = state.blocklist.merged(with: list)
        log("added items to the running block")
    case .unlock:
        guard state.active, state.mode == .password else { return }
        guard state.retryWaitSeconds <= 0 else {
            log("unlock attempt ignored — next try allowed in \(formatDuration(state.retryWaitSeconds))")
            return
        }
        if let password = req.password, checkSecret(password) {
            endSession(reason: "right password entered — block lifted")
        } else {
            // 3 free tries, then 30s, 1m, 2m, 4m… capped at 15 minutes between guesses.
            state.failedAttempts += 1
            let n = state.failedAttempts
            let wait = n < 3 ? 0 : min(30 * pow(2, Double(min(n - 3, 5))), 900)
            state.retryAtLockedSeconds = state.lockedSeconds + wait
            log("wrong password (\(n) so far)" + (wait > 0 ? " — next try in \(formatDuration(wait))" : ""))
        }
    }
    lastHostsBlock = nil // force a hosts refresh
}

func describe(_ list: Blocklist) -> String {
    "\(list.apps.count) apps, \(list.sites.count) sites, \(list.keywords.count) words" + (list.hasTask ? ", task mode" : "")
}

func begin(mode: BlockMode, duration: Double, list: Blocklist, name: String?) {
    state.active = true
    state.blockName = name
    history.sessions.append(Session(start: Date(), mode: mode, name: name))
    saveHistory()
    state.mode = mode
    state.remainingSeconds = duration
    state.totalSeconds = duration
    state.lockedSeconds = 0
    state.failedAttempts = 0
    state.retryAtLockedSeconds = 0
    state.startedAt = Date()
    state.blocklist = list
}

func endSession(reason: String = "timer finished — block lifted") {
    log(reason)
    if let i = history.sessions.indices.last, history.sessions[i].end == nil {
        history.sessions[i].end = Date()
        history.sessions[i].seconds = state.lockedSeconds
    }
    saveHistory()
    state.blockName = nil
    state.active = false
    state.mode = .timer
    state.remainingSeconds = 0
    state.failedAttempts = 0
    state.retryAtLockedSeconds = 0
    state.blocklist = Blocklist()
    applyHosts(sites: [])
    setImmutable(false)
    try? fm.removeItem(atPath: Paths.secretFile)
    kickAgent() // the agent notices and goes idle
}

// MARK: - Password (salted PBKDF2-SHA256, kept in a root-only file)

struct Secret: Codable { let salt: Data; let hash: Data; let rounds: UInt32 }

func pbkdf2(_ password: String, salt: Data, rounds: UInt32) -> Data {
    var out = Data(count: 32)
    let pw = Array(password.utf8)
    out.withUnsafeMutableBytes { outBuf in
        salt.withUnsafeBytes { saltBuf in
            _ = CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), pw.map { Int8(bitPattern: $0) }, pw.count,
                saltBuf.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                outBuf.bindMemory(to: UInt8.self).baseAddress, 32)
        }
    }
    return out
}

func storeSecret(_ password: String) -> Bool {
    var salt = Data(count: 16)
    let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) } == errSecSuccess
    guard ok else { return false }
    let secret = Secret(salt: salt, hash: pbkdf2(password, salt: salt, rounds: 200_000), rounds: 200_000)
    guard let data = try? JSONEncoder().encode(secret) else { return false }
    try? fm.removeItem(atPath: Paths.secretFile)
    return fm.createFile(atPath: Paths.secretFile, contents: data, attributes: [.posixPermissions: 0o600])
}

func checkSecret(_ password: String) -> Bool {
    guard let data = fm.contents(atPath: Paths.secretFile),
          let secret = try? JSONDecoder().decode(Secret.self, from: data) else { return false }
    let candidate = pbkdf2(password, salt: secret.salt, rounds: secret.rounds)
    // Constant-time compare.
    guard candidate.count == secret.hash.count else { return false }
    return zip(candidate, secret.hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
}

// MARK: - Processes

struct ProcInfo { let pid: pid_t; let path: String }

func allProcesses() -> [ProcInfo] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard n > 0 else { return [] }
    var result: [ProcInfo] = []
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    for pid in pids.prefix(Int(n)) where pid > 1 {
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        if len > 0 { result.append(ProcInfo(pid: pid, path: String(cString: buf))) }
    }
    return result
}

struct BundleIdentity { let bundleID: String; let names: [String] }
var bundleCache: [String: BundleIdentity] = [:]

/// "/Applications/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/x"
///  -> "/Applications/Discord.app" (outermost bundle, so helpers die with the app)
func outermostAppBundle(of path: String) -> String? {
    guard let r = path.range(of: ".app/", options: .caseInsensitive) else { return nil }
    return String(path[..<r.lowerBound]) + ".app"
}

func identity(ofBundle bundlePath: String) -> BundleIdentity {
    if let cached = bundleCache[bundlePath] { return cached }
    let info = NSDictionary(contentsOfFile: bundlePath + "/Contents/Info.plist") as? [String: Any] ?? [:]
    let fileName = ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
    var names = [fileName]
    for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
        if let v = info[key] as? String { names.append(v) }
    }
    let id = BundleIdentity(bundleID: (info["CFBundleIdentifier"] as? String ?? "").lowercased(),
                            names: names.map { $0.lowercased() })
    bundleCache[bundlePath] = id
    return id
}

/// Never killed, whatever is in the list — killing these would log the user out
/// or break the machine rather than block anything.
let protectedBundleIDs: Set<String> = [
    "com.apple.finder", "com.apple.loginwindow", "com.apple.dock", "com.apple.systemuiserver",
    "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.windowmanager",
    "com.deadbolt.app", "com.deadbolt.agent",
]

/// Browsers whose tabs the agent can't read via AppleScript. If keywords are
/// blocked they are closed outright, otherwise they'd be an easy way around it.
let uninspectableBrowsers = [
    "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
    "app.zen-browser.zen", "org.torproject.torbrowser", "com.operasoftware.opera",
    "com.operasoftware.operagx", "com.kagi.kagimacos", "company.thebrowser.dia",
    "org.waterfoxproject.waterfox", "net.mullvad.mullvadbrowser", "org.chromium.thorium",
    "com.duckduckgo.macos.browser", "org.librewolf.librewolf",
]

/// Browsers the agent inspects. Closed if the agent isn't running.
let inspectableBrowsers = [
    "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
    "com.google.chrome.canary", "com.google.chrome.beta", "org.chromium.chromium",
    "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi.vivaldi", "company.thebrowser.browser",
]

func killMatching(_ targets: [String], processes: [ProcInfo], reason: String) {
    let wanted = Set(targets.map { $0.lowercased() })
    guard !wanted.isEmpty else { return }
    var killedBundles = Set<String>()
    for proc in processes {
        // App extensions (.appex) are run by system services (Spotlight, Share menu…),
        // not by the app itself. Killing them blocks nothing and they'd just respawn.
        if proc.path.contains(".appex/") { continue }
        guard let bundle = outermostAppBundle(of: proc.path) else { continue }
        let id = identity(ofBundle: bundle)
        if protectedBundleIDs.contains(id.bundleID) { continue }
        if wanted.contains(id.bundleID) || id.names.contains(where: wanted.contains) {
            kill(proc.pid, SIGKILL)
            killedBundles.insert((bundle as NSString).lastPathComponent)
        }
    }
    for b in killedBundles.sorted() {
        log("closed \(b) (\(reason))")
        history.count((b as NSString).deletingPathExtension)
    }
    if !killedBundles.isEmpty { saveHistory() }
}

// MARK: - /etc/hosts

let hostsPath = "/private/etc/hosts"
var lastHostsBlock: String?

func flushDNS(restart: Bool = false) {
    run("/usr/bin/dscacheutil", ["-flushcache"])
    run("/usr/bin/killall", restart ? ["mDNSResponder"] : ["-HUP", "mDNSResponder"])
    if restart { reconnectWARP() }
}

/// Cloudflare WARP's DNS proxy keeps its own cache, which outlives macOS's flush and kept
/// serving 0.0.0.0 for sites after a block ended. Reconnecting it (only if it was connected)
/// clears that cache.
func reconnectWARP() {
    let cli = ["/usr/local/bin/warp-cli", "/opt/homebrew/bin/warp-cli",
               "/Applications/Cloudflare WARP.app/Contents/Resources/warp-cli"].first { fm.isExecutableFile(atPath: $0) }
    guard let cli else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: cli)
    p.arguments = ["status"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return }
    p.waitUntilExit()
    let status = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    guard status.contains("Connected") else { return }
    run(cli, ["disconnect"])
    Thread.sleep(forTimeInterval: 1)
    run(cli, ["connect"])
    log("reconnected Cloudflare WARP to clear its DNS cache")
}

func applyHosts(sites: [String]) {
    let block = HostsFile.block(for: sites)
    let current = (try? String(contentsOfFile: hostsPath, encoding: .utf8)) ?? ""
    let desired = HostsFile.strip(current) + (block.isEmpty ? "" : "\n" + block)
    lastHostsBlock = block
    guard desired != current else { return }
    let tmp = hostsPath + ".deadbolt.tmp"
    guard fm.createFile(atPath: tmp, contents: Data(desired.utf8), attributes: [.posixPermissions: 0o644]) else { return }
    chown(tmp, 0, 0)
    _ = rename(tmp, hostsPath)
    flushDNS()
    // macOS sometimes keeps serving the old answer right after a flush (browsers
    // re-query while it's reloading), so flush again shortly after.
    // A HUP doesn't always clear mDNSResponder's memory (seen with VPN/DNS-proxy apps like
    // Tailscale and WARP installed), so follow up with a full restart — launchd relaunches it at once.
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { flushDNS(restart: true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { flushDNS(restart: true) }
    log(block.isEmpty ? "removed site blocks from /etc/hosts" : "wrote \(sites.count) site(s) to /etc/hosts")
}

var hostsCheckCounter = 0
func enforceHosts() {
    hostsCheckCounter += 1
    // Re-read the file every 2s so manual edits get reverted quickly.
    if lastHostsBlock == nil || hostsCheckCounter % 2 == 0 {
        applyHosts(sites: state.blocklist.sites)
    }
}

// MARK: - Making uninstalling harder mid-block

let protectedFiles = [Paths.daemonPlist, Paths.agentPlist,
                      Paths.supportDir + "/deadboltd", Paths.agentExecutable]
var immutableSet = false

/// Sets the system-immutable flag so the helper can't be deleted with a plain
/// `sudo rm` while a block is running. Cleared when the timer ends.
func setImmutable(_ on: Bool) {
    guard on != immutableSet else { return }
    immutableSet = on
    for f in protectedFiles where fm.fileExists(atPath: f) {
        run("/usr/bin/chflags", [on ? "schg" : "noschg", f])
    }
}

// MARK: - Browser agent supervision

func consoleUID() -> uid_t? {
    var st = stat()
    guard stat("/dev/console", &st) == 0, st.st_uid != 0 else { return nil }
    return st.st_uid
}

var agentMissingSince: Double?
var lastAgentKick: Double = 0

func kickAgent() {
    guard let uid = consoleUID() else { return }
    let domain = "gui/\(uid)"
    run("/bin/launchctl", ["enable", "\(domain)/\(Paths.agentLabel)"])
    run("/bin/launchctl", ["bootstrap", domain, Paths.agentPlist])
    run("/bin/launchctl", ["kickstart", "\(domain)/\(Paths.agentLabel)"])
}

func superviseAgent(processes: [ProcInfo], now: Double) {
    let list = state.blocklist
    guard list.needsBrowserAgent, consoleUID() != nil else {
        agentMissingSince = nil
        return
    }
    let running = processes.contains { $0.path == Paths.agentExecutable }
    if running { agentMissingSince = nil; return }
    if agentMissingSince == nil { agentMissingSince = now }
    if now - lastAgentKick > 3 {
        lastAgentKick = now
        kickAgent()
    }
    // Fail closed: no agent watching tabs means no browsers.
    if now - (agentMissingSince ?? now) > 4 {
        killMatching(inspectableBrowsers, processes: processes, reason: "browser watcher not running")
        // Task mode: the agent is also what checks prompts in AI chat apps.
        if list.hasTask { killMatching(aiChatApps, processes: processes, reason: "prompt checker not running") }
    }
}

// MARK: - Main loop

func ensureBlockPage() {
    // `?why=` carries Task mode's reason ("Off-task: …"), shown under the heading.
    let html = """
    <!doctype html><meta charset="utf-8"><title>Blocked</title>
    <style>body{font:16px -apple-system,system-ui;display:grid;place-items:center;height:100vh;margin:0;background:#111;color:#eee}
    h1{font-weight:600;margin:0 0 8px}p{color:#999;margin:0;max-width:34em}#why{color:#e5432a;margin-bottom:10px}</style>
    <div><h1>Blocked by Deadbolt</h1><p id="why"></p><p>This stays blocked until the block ends.</p></div>
    <script>var w=new URLSearchParams(location.search).get("why");if(w)document.getElementById("why").textContent=w;</script>
    """
    if fm.contents(atPath: Paths.blockPage) == Data(html.utf8) { return }
    try? fm.removeItem(atPath: Paths.blockPage)
    fm.createFile(atPath: Paths.blockPage, contents: Data(html.utf8), attributes: [.posixPermissions: 0o644])
}

setupDirectories()
ensureBlockPage()
if state.active {
    log(state.mode == .password ? "daemon started — resuming password block"
        : "daemon started — resuming block with \(formatDuration(state.remainingSeconds)) left")
} else {
    applyHosts(sites: []) // clean up anything stale
}

var lastTick = monotonicSeconds()

func tick() {
    let now = monotonicSeconds()
    let delta = max(0, now - lastTick)
    lastTick = now

    processInbox()

    if state.active {
        state.lockedSeconds += delta
        if let i = history.sessions.indices.last, history.sessions[i].end == nil {
            history.sessions[i].seconds = state.lockedSeconds
            historyTicks += 1
            if historyTicks % 30 == 0 { saveHistory() }
        }
        if state.mode == .timer { state.remainingSeconds -= delta }
        if state.mode == .timer && state.remainingSeconds <= 0 {
            endSession()
        } else {
            let procs = allProcesses()
            var apps = state.blocklist.apps
            if !state.blocklist.keywords.isEmpty || state.blocklist.hasTask { apps += uninspectableBrowsers }
            killMatching(apps, processes: procs, reason: "blocked")
            enforceHosts()
            superviseAgent(processes: procs, now: now)
            setImmutable(true)
        }
    }
    saveState()
}

signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler {
    // Save and exit, but leave /etc/hosts blocked: stopping the daemon must not lift a block.
    if state.active { log("daemon stopped mid-block — the block resumes when it restarts") }
    saveState()
    exit(0)
}
termSource.resume()

let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(1000), leeway: .milliseconds(100))
timer.setEventHandler(handler: tick)
timer.resume()
dispatchMain()
