// deadboltctl: command-line client.
//   deadboltctl status
//   deadboltctl start 2h --app com.hnc.Discord --site youtube.com --word minecraft [--lockdown]
//   deadboltctl start-password --site youtube.com      (asks for the password)
//   deadboltctl unlock                                  (asks for the password)
//   deadboltctl extend 30m
//   deadboltctl add --site reddit.com
//   deadboltctl start 2h --task "study for my physics exams"
//   deadboltctl judge "study for my physics exams" video "MrBeast Survives 100 Days"
import Foundation
import DeadboltCore
import DeadboltJudge

func usage() -> Never {
    print("""
    usage:
      deadboltctl status
      deadboltctl start <duration> [--app ID|Name]... [--site domain]... [--word text]... [--lockdown]
      deadboltctl start-password [--app ...] [--site ...] [--word ...] [--lockdown]
      deadboltctl unlock
      deadboltctl extend <duration>
      deadboltctl add [--app ...] [--site ...] [--word ...]
      deadboltctl judge <task> <video|page|site|chat|prompt> <text>   (try Task mode's model)
    --task "<what you're working on>" turns on Task mode for start / start-password.
    durations: 90 (minutes), 45m, 2h, 1h30m
    """)
    exit(2)
}

func parseList(_ args: ArraySlice<String>) -> Blocklist {
    var list = Blocklist()
    var it = args.makeIterator()
    while let a = it.next() {
        switch a {
        case "--app": if let v = it.next() { list.apps.append(v) }
        case "--site": if let v = it.next() { list.sites.append(v) }
        case "--word": if let v = it.next() { list.keywords.append(v) }
        case "--lockdown": list.apps += lockdownApps
        case "--task": if let v = it.next() { list.task = v }
        default: print("unknown option \(a)"); usage()
        }
    }
    return list
}

func readPassword(_ prompt: String) -> String {
    guard let p = getpass(prompt) else { return "" }
    return String(cString: p)
}

func submit(_ r: BlockRequest) {
    do { try r.submit(); print("sent. Run `deadboltctl status` in a second to check") }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
}

let args = CommandLine.arguments.dropFirst()
guard let cmd = args.first else { usage() }
switch cmd {
case "status":
    guard let s = BlockState.load() else { print("helper not installed (no state file)"); exit(1) }
    if s.active, let task = s.blocklist.task { print("TASK MODE: \(task)") }
    if s.active && s.mode == .password {
        print("BLOCK ACTIVE: locked until the password is entered (\(formatDuration(s.lockedSeconds)) so far)")
        if s.retryWaitSeconds > 0 { print("  next unlock try in \(formatDuration(s.retryWaitSeconds))") }
        print("  apps:  \(s.blocklist.apps.joined(separator: ", "))")
        print("  sites: \(s.blocklist.sites.joined(separator: ", "))")
        print("  words: \(s.blocklist.keywords.joined(separator: ", "))")
    } else if s.active {
        print("BLOCK ACTIVE: \(formatDuration(s.remainingSeconds)) left")
        print("  apps:  \(s.blocklist.apps.joined(separator: ", "))")
        print("  sites: \(s.blocklist.sites.joined(separator: ", "))")
        print("  words: \(s.blocklist.keywords.joined(separator: ", "))")
    } else {
        print("no block running")
    }
    print("\nrecent log:"); s.log.suffix(8).forEach { print("  \($0)") }
case "start":
    guard let d = args.dropFirst().first.flatMap(parseDuration) else { usage() }
    submit(BlockRequest(action: .start, durationSeconds: d, blocklist: parseList(args.dropFirst(2))))
case "start-password":
    let list = parseList(args.dropFirst())
    let pw = readPassword("Password for this block: ")
    guard pw.count >= minPasswordLength else { print("error: needs at least \(minPasswordLength) characters"); exit(1) }
    guard readPassword("Type it again: ") == pw else { print("error: those don't match"); exit(1) }
    submit(BlockRequest(action: .start, blocklist: list, mode: .password, password: pw))
case "unlock":
    submit(BlockRequest(action: .unlock, password: readPassword("Password: ")))
case "extend":
    guard let d = args.dropFirst().first.flatMap(parseDuration) else { usage() }
    submit(BlockRequest(action: .extend, durationSeconds: d))
case "judge":
    let a = Array(args.dropFirst())
    guard a.count >= 3 else { usage() }
    let kinds: [String: JudgeKind] = ["video": .video, "page": .page, "site": .site, "chat": .chatTitle, "prompt": .prompt]
    guard let kind = kinds[a[1]] else { usage() }
    let sema = DispatchSemaphore(value: 0)
    Task {
        do {
            let start = Date()
            let v = try await Judge.judge(task: a[0], kind: kind, content: a[2...].joined(separator: " "))
            print("\(v.allowed ? "ALLOW" : "BLOCK"): \(v.reason)  (\(String(format: "%.1f", Date().timeIntervalSince(start)))s)")
        } catch {
            print("error: \(error)")
        }
        sema.signal()
    }
    sema.wait()
case "suggest":
    // What the app's "Suggest apps and sites to block" button picks.
    guard let task = args.dropFirst().first else { usage() }
    let s = suggestedBlocks(task: task, apps: installedApps(), sites: commonDistractingSites)
    print("apps: \(s.apps.map(\.name).joined(separator: ", "))")
    print("sites (\(s.sites.count) of \(commonDistractingSites.count)), not suggested: "
          + commonDistractingSites.filter { !s.sites.contains($0) }.joined(separator: ", "))
case "add":
    submit(BlockRequest(action: .add, blocklist: parseList(args.dropFirst())))
default:
    usage()
}
