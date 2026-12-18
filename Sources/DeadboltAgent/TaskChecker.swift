import Foundation
@preconcurrency import DeadboltCore
@preconcurrency import DeadboltJudge

/// Holds the model's verdicts for the running task and asks for new ones, one at a time
/// (the on-device model runs one request at a time anyway). Main thread only.
final class TaskChecker: @unchecked Sendable {
    private(set) var task: String?
    private var verdicts: [String: TaskVerdict] = [:]
    private var queue: [(key: String, kind: JudgeKind, content: String)] = []
    private var queued = Set<String>()
    private var retryAt: [String: Date] = [:]
    private var busy = false
    /// Identifies the request in flight, so a late answer from one that timed out is ignored.
    private var inFlight = 0
    /// A model call that hasn't answered by then is given up on and retried. One call that
    /// never returned used to stop every later check, since they run one at a time.
    private let timeoutSeconds: Double = 15
    /// Why the model can't be used right now (nil = it can). Rechecked every 10 seconds.
    private(set) var modelProblem: String? = Judge.unavailableReason
    private var lastModelCheck = Date()

    /// Called every tick with the running block's task (nil when there isn't one).
    func update(task: String?) {
        if task != self.task {
            self.task = task
            verdicts = [:]; queue = []; queued = []; retryAt = [:]
        }
        if Date().timeIntervalSince(lastModelCheck) > 10 {
            lastModelCheck = Date()
            modelProblem = Judge.unavailableReason
        }
    }

    /// The verdict if there is one. Otherwise asks the model and returns nil for now.
    func verdict(key: String, kind: JudgeKind, content: String) -> TaskVerdict? {
        if let v = verdicts[key] { return v }
        guard task != nil, modelProblem == nil, !queued.contains(key) else { return nil }
        if let t = retryAt[key], t > Date() { return nil }
        queue.append((key, kind, content))
        queued.insert(key)
        pump()
        return nil
    }

    private func pump() {
        guard !busy, let task, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        busy = true
        inFlight += 1
        let id = inFlight
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
            guard self.busy, self.inFlight == id else { return }
            print("model didn't answer about \(item.key) in \(Int(self.timeoutSeconds))s, will retry in 20s")
            self.inFlight += 1
            self.busy = false
            self.queued.remove(item.key)
            self.retryAt[item.key] = Date().addingTimeInterval(20)
            self.pump()
        }
        Task {
            var result: TaskVerdict?
            var retry = false
            do {
                result = try await Judge.judge(task: task, kind: item.kind, content: item.content)
            } catch JudgeError.busy {
                retry = true
                print("rate-limited by macOS, will retry \(item.key) in 20s")
            } catch JudgeError.unavailable(let why) {
                retry = true
                DispatchQueue.main.async { self.modelProblem = why }
            } catch {
                // The model wouldn't judge it (e.g. its safety filter tripped). Let it through
                // rather than block something that may well be on-task.
                result = TaskVerdict(allowed: true, reason: "couldn't be checked")
                print("judge failed for \(item.key): \(error)")
            }
            DispatchQueue.main.async {
                guard self.inFlight == id else { return }  // timed out; already retried
                self.busy = false
                self.queued.remove(item.key)
                guard self.task == task else { self.pump(); return }
                if let result {
                    self.verdicts[item.key] = result
                    print("\(result.allowed ? "allowed" : "BLOCKED") \(item.key): \(result.reason)")
                } else if retry {
                    self.retryAt[item.key] = Date().addingTimeInterval(20)
                }
                self.pump()
            }
        }
    }
}
