// Checks AI chat prompts against the task *before* they're sent.
//
// A keyboard/mouse event tap (needs the Accessibility permission) watches for
// Return and for clicks on a "Send" button. When the focused app is an AI chat
// app, or a browser showing an AI chat site, it reads the text you typed through
// the Accessibility API, holds the event back, and asks the model. On-task: the
// Return or click is replayed and the message goes. Off-task: it's dropped and a
// notice says why. The text stays in the box so you can rewrite it.
//
// The model sometimes blocks real work, so pressing Return (or Send) again on the
// same blocked text within a few seconds sends it anyway — a few times per block.
//
// The tap runs on its own thread, so a slow browser script on the main thread
// never delays your typing.

import AppKit
import ApplicationServices
import DeadboltCore
import DeadboltJudge

/// Marks events we replay so the tap lets them through.
private let replayTag: Int64 = 0x0DEA_DB01

private let chromiumBrowsers: Set<String> = [
    "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.canary", "org.chromium.chromium",
    "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi.vivaldi", "company.thebrowser.browser",
]
private let safariBrowsers: Set<String> = ["com.apple.safari", "com.apple.safaritechnologypreview"]
private let aiApps = Set(aiChatApps.map { $0.lowercased() })

final class PromptGate: @unchecked Sendable {
    private let lock = NSLock()
    // Guarded by `lock` (read on the tap thread, written on the main thread).
    private var _task: String?
    private var _modelOK = false
    private var cache: [String: TaskVerdict] = [:]
    private var checking = false
    private var swallowNextMouseUp = false
    /// The last blocked prompt and when, for "send anyway".
    private var lastBlocked: (text: String, at: Date)?
    private var overridesUsed = 0
    static let maxOverrides = 3
    static let overrideWindow: TimeInterval = 8

    private var tap: CFMachPort?
    private var thread: Thread?

    /// Whether prompts are actually being checked right now.
    var isWorking: Bool { tap != nil && AXIsProcessTrusted() }

    /// Main thread, every tick.
    func update(task: String?, modelOK: Bool) {
        lock.lock()
        if task != _task { cache = [:]; lastBlocked = nil; overridesUsed = 0 }
        _task = task
        _modelOK = modelOK
        lock.unlock()
        if task != nil && tap == nil && AXIsProcessTrusted() { start() }
        if let tap, task != nil, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Shows macOS's "allow Accessibility" prompt (once per agent launch).
    private var asked = false
    func askForPermissionIfNeeded() {
        guard !asked, !AXIsProcessTrusted() else { return }
        asked = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private func start() {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: { _, type, event, info in
            let gate = Unmanaged<PromptGate>.fromOpaque(info!).takeUnretainedValue()
            return gate.handle(type: type, event: event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            print("couldn't create the prompt event tap")
            return
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let t = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        t.name = "prompt-gate"
        t.start()
        thread = t
        print("prompt gate on")
    }

    // MARK: Tap thread

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == replayTag { return pass }

        lock.lock()
        let task = _task, modelOK = _modelOK
        if type == .leftMouseUp {
            let swallow = swallowNextMouseUp
            swallowNextMouseUp = false
            lock.unlock()
            return swallow ? nil : pass
        }
        lock.unlock()
        guard let task else { return pass }

        if type == .keyDown {
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            guard key == 36 || key == 76 else { return pass } // Return, keypad Enter
            // Shift/Option+Return insert a new line in every chat app; they don't send.
            if event.flags.contains(.maskShift) || event.flags.contains(.maskAlternate) { return pass }
        }

        guard let ctx = chatContext(clickAt: type == .leftMouseDown ? event.location : nil) else { return pass }
        let text = ctx.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return pass }

        lock.lock()
        let cached = cache[text]
        let busy = checking
        if cached == nil && !busy { checking = true }
        // "Send anyway": the same blocked text again, soon after, with overrides left.
        var override = false
        if cached?.allowed == false, let last = lastBlocked, last.text == text,
           Date().timeIntervalSince(last.at) <= Self.overrideWindow, overridesUsed < Self.maxOverrides {
            override = true
            overridesUsed += 1
            lastBlocked = nil
        }
        let left = Self.maxOverrides - overridesUsed
        if type == .leftMouseDown { swallowNextMouseUp = cached?.allowed != true && !override }
        lock.unlock()

        if let cached {
            if cached.allowed { return pass }
            if override {
                print("prompt sent anyway (\(left) left): \(cached.reason)")
                notify("Sent anyway. \(left == 0 ? "That was your last one this block." : "\(left) left this block.")", seconds: 3)
                return pass
            }
            notifyBlocked(text: text, reason: cached.reason, task: task)
            return nil
        }
        if busy { return nil } // already checking a prompt; ignore repeat presses
        guard modelOK else {
            lock.lock(); checking = false; lock.unlock()
            notify("Not sent — prompts can't be checked because the on-device model is unavailable.", alert: true)
            return nil
        }

        notify("Checking your prompt against your task…", seconds: 8)
        let replay = event.copy()
        let pid = ctx.pid
        Task.detached {
            var verdict: TaskVerdict
            do {
                verdict = try await Judge.judge(task: task, kind: .prompt, content: text)
            } catch JudgeError.failed {
                verdict = TaskVerdict(allowed: true, reason: "couldn't be checked")
            } catch {
                // Rate-limited or unavailable: don't cache, so the next press tries again.
                self.lock.withLock { self.checking = false }
                self.notify("Not sent — the prompt couldn't be checked just now (\(error)). Try again in a moment.", alert: true)
                return
            }
            self.lock.withLock {
                self.cache[text] = verdict
                self.checking = false
            }
            print("prompt \(verdict.allowed ? "allowed" : "BLOCKED"): \(verdict.reason)")
            if verdict.allowed {
                self.notify("On-task — sent.", seconds: 1.5)
                // Only replay into the same app, so a Return never lands somewhere else.
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let replay {
                    self.replay(replay)
                }
            } else {
                self.notifyBlocked(text: text, reason: verdict.reason, task: task)
            }
        }
        return nil
    }

    private func replay(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: replayTag)
        if event.type == .keyDown {
            event.post(tap: .cgSessionEventTap)
            if let up = event.copy() {
                up.type = .keyUp
                up.setIntegerValueField(.eventSourceUserData, value: replayTag)
                up.post(tap: .cgSessionEventTap)
            }
        } else if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: event.location, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: event.location, mouseButton: .left) {
            down.setIntegerValueField(.eventSourceUserData, value: replayTag)
            up.setIntegerValueField(.eventSourceUserData, value: replayTag)
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
    }

    /// The off-task notice, and the start of the "send anyway" window.
    private func notifyBlocked(text: String, reason: String, task: String) {
        let left = lock.withLock { () -> Int in
            lastBlocked = (text, Date())
            return Self.maxOverrides - overridesUsed
        }
        let hint = left > 0
            ? "Wrong? Press Return again within \(Int(Self.overrideWindow))s to send anyway (\(left) left this block)."
            : "No “send anyway” left this block — rewrite it to fit your task."
        notify("Not sent — off-task. \(reason)\nYour task: \(task)\n\(hint)", seconds: Self.overrideWindow, alert: true)
    }

    private func notify(_ text: String, seconds: Double = 6, alert: Bool = false) {
        DispatchQueue.main.async { HUD.shared.show(text, seconds: seconds, alert: alert) }
    }

    // MARK: Accessibility

    struct ChatContext { let pid: pid_t; let text: String }

    /// If the focused app is an AI chat (app or site), the text in its focused input.
    /// For a click, only when the click is on a Send button.
    private func chatContext(clickAt point: CGPoint?) -> ChatContext? {
        // NSWorkspace, not the system-wide AX "focused application": that one returned
        // nothing while Claude was in front, so no prompt was ever checked.
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundle = front.bundleIdentifier?.lowercased() else { return nil }
        let pid = front.processIdentifier
        let appEl = AXUIElementCreateApplication(pid)
        let isApp = aiApps.contains(bundle)
        guard isApp || chromiumBrowsers.contains(bundle) || safariBrowsers.contains(bundle) else { return nil }
        AXUIElementSetMessagingTimeout(appEl, 0.25)
        guard let focused: AXUIElement = attr(appEl, kAXFocusedUIElementAttribute) else { return nil }
        if !isApp {
            // In a browser, only when the text box is inside an AI chat page.
            guard let url = webAreaURL(of: focused), isAIChatURL(url) != nil else { return nil }
        }
        if let point {
            guard isSendButton(at: point, app: appEl) else { return nil }
        }
        guard let text = textValue(of: focused) else { return nil }
        return ChatContext(pid: pid, text: text)
    }

    private func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success, let value else { return nil }
        return value as? T
    }

    private func webAreaURL(of element: AXUIElement) -> String? {
        var el: AXUIElement? = element
        for _ in 0..<40 {
            guard let cur = el else { return nil }
            if (attr(cur, kAXRoleAttribute) as String?) == "AXWebArea" {
                if let url: URL = attr(cur, "AXURL") { return url.absoluteString }
                if let s: String = attr(cur, "AXURL") { return s }
            }
            el = attr(cur, kAXParentAttribute)
        }
        return nil
    }

    private func textValue(of element: AXUIElement) -> String? {
        if let s: String = attr(element, kAXValueAttribute), !s.isEmpty { return s }
        // Some rich-text editors expose the text only on a child.
        if let kids: [AXUIElement] = attr(element, kAXChildrenAttribute) {
            let parts = kids.prefix(50).compactMap { (attr($0, kAXValueAttribute) as String?) }
            let joined = parts.joined(separator: "\n")
            if !joined.isEmpty { return joined }
        }
        return nil
    }

    private func isSendButton(at point: CGPoint, app: AXUIElement) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return false }
        var el = hit
        // The hit is often the icon inside the button; check a few ancestors.
        for _ in 0..<4 {
            guard let cur = el else { return false }
            let role: String = attr(cur, kAXRoleAttribute) ?? ""
            if role == "AXButton" {
                let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                    .compactMap { (attr(cur, $0) as String?)?.lowercased() }
                return labels.contains { $0.contains("send") || $0.contains("submit") }
            }
            el = attr(cur, kAXParentAttribute)
        }
        return false
    }

    /// Chromium browsers and Electron apps (Claude, ChatGPT…) only build their
    /// accessibility tree for web content when asked, and can drop it again (a reload,
    /// a new window), so the request is repeated every few seconds. Main thread, every tick.
    private var lastEnabled: [pid_t: Date] = [:]
    func enableWebAccessibility(for app: NSRunningApplication) {
        let id = app.bundleIdentifier?.lowercased() ?? ""
        guard chromiumBrowsers.contains(id) || aiApps.contains(id) else { return }
        let pid = app.processIdentifier
        if let t = lastEnabled[pid], Date().timeIntervalSince(t) < 5 { return }
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 0.5)
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        lastEnabled[pid] = Date()
    }
}
