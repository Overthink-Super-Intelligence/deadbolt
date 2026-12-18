import AppKit
import DeadboltCore
import DeadboltJudge
import SwiftUI

/// The "Task" tab of the block editor.
struct TaskTab: View {
    @EnvironmentObject var model: Model
    @Binding var draft: BlockSet
    @State private var suggesting = false
    @State private var result: String?

    private var taskText: Binding<String> {
        Binding(get: { draft.task ?? "" }, set: { draft.task = String($0.prefix(maxTaskLength)) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InputField(placeholder: "What's this block for? e.g. Study for my physics exams", text: taskText)
            Text("Optional. With a task, the on-device model checks what you open against it and blocks what doesn't fit:")
                .font(.system(size: 12)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 7) {
                Fact("YouTube videos, by title. Shorts are always blocked.")
                Fact("Prompts to Claude, ChatGPT, Gemini and other AI chats, before they're sent, in the browser and in their apps.")
                Fact("Other websites, and single posts on Reddit, X and similar sites. Feeds are blocked.")
            }
            Text("Everything is checked on this Mac. Nothing is sent anywhere. When unsure, the model lets it through.")
                .font(.system(size: 12)).foregroundStyle(Ink.muted)

            if let problem = model.modelProblem {
                Notice(text: problem + " Until it's on, Task mode blocks AI chats and videos outright instead of checking them.",
                       action: ("Open settings", {
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                       }))
            }

            HStack(spacing: 10) {
                Button { suggest() } label: {
                    Label(suggesting ? "Thinking…" : "Suggest apps and sites to block", systemImage: "sparkles")
                }
                .buttonStyle(PrintButton(kind: .plain))
                .disabled(!draft.hasTask || suggesting || model.modelProblem != nil)
                if suggesting { ProgressView().controlSize(.small) }
                if let result { Text(result).font(.system(size: 12)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
    }

    private func suggest() {
        guard let task = draft.task, draft.hasTask else { return }
        suggesting = true
        result = nil
        Task {
            do {
                let s = try await model.suggestBlocks(for: task, existing: draft)
                draft.apps += s.apps
                draft.sites += s.sites
                result = s.apps.isEmpty && s.sites.isEmpty
                    ? "Nothing to add."
                    : "Added \(plural(s.apps.count, "app")) and \(plural(s.sites.count, "site")). Check them in the Apps and Websites tabs."
            } catch {
                result = "Couldn't suggest: \(error)"
            }
            suggesting = false
        }
    }
}

/// Shown on the start sheet for a Task mode block.
struct TaskStartNote: View {
    @EnvironmentObject var model: Model
    let task: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "scope").foregroundStyle(Ink.red)
                Text(task).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
            }
            Text(model.modelProblem == nil
                 ? "Videos, sites and AI chat prompts that don't fit this task are blocked. The first time, macOS asks to let DeadboltAgent use Accessibility. Allow it, or AI chats are blocked outright."
                 : "\(model.modelProblem!) AI chats and YouTube videos will be blocked outright instead of checked.")
                .font(.system(size: 12)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.panel))
    }
}

/// Settings card: what Task mode needs and whether it has it.
struct TaskModeSettingsCard: View {
    @EnvironmentObject var model: Model

    var body: some View {
        Card {
            CardHeader("Task mode", caption: "Checks videos, sites and AI chat prompts against a block's task.")
            VStack(spacing: 0) {
                StatusRow(title: "On-device model",
                          detail: model.modelProblem ?? "Apple Intelligence is on. Everything is checked on this Mac.",
                          ok: model.modelProblem == nil, okText: "Ready", badText: "Unavailable")
                Rectangle().fill(Ink.line).frame(height: 1)
                StatusRow(title: "Prompt checker",
                          detail: "DeadboltAgent needs Accessibility to read AI chat prompts before they're sent. macOS asks when a Task mode block starts.",
                          ok: !model.taskProblems.contains { $0.contains("Accessibility") },
                          okText: model.isActive && model.state?.blocklist.hasTask == true ? "Allowed" : "Asked at start",
                          badText: "Not allowed")
            }
            HStack(spacing: 8) {
                Button("Open Accessibility settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(PrintButton(kind: .plain))
                Button("Open Apple Intelligence settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                }
                .buttonStyle(PrintButton(kind: .plain))
            }
            .padding(.top, 14)
        }
    }
}
