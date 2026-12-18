import AppKit
import DeadboltCore
import SwiftUI

struct SettingsPage: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageHeader(title: "Settings", subtitle: "What's running, browser access and how to remove Deadbolt.")

            Card {
                CardHeader("Status")
                VStack(spacing: 0) {
                    StatusRow(title: "Blocking helper",
                              detail: "Runs as root. Closes blocked apps, blocks sites and keeps the timer.",
                              ok: model.helperResponding,
                              okText: "Running",
                              badText: model.helperInstalled ? "Not responding" : "Not installed")
                    Rectangle().fill(Ink.line).frame(height: 1)
                    StatusRow(title: "Browser watcher",
                              detail: "Checks browser tabs for blocked sites and words during a block.",
                              ok: model.agentRunning, okText: "Running", badText: "Not running")
                    Rectangle().fill(Ink.line).frame(height: 1)
                    StatusRow(title: "Current block",
                              detail: model.isActive ? (model.state?.blockName ?? "Untitled") : "Nothing is blocked right now.",
                              ok: true, okText: model.isActive ? "Active" : "None", neutral: !model.isActive)
                }
            }

            Card {
                CardHeader("Browser access")
                if model.deniedBrowsers.isEmpty {
                    Text("Safari, Chrome, Brave, Edge, Arc, Vivaldi and Chromium are checked during blocks. Firefox and other browsers whose tabs can't be read are closed while words are blocked.")
                        .font(.system(size: 13)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Notice(text: "Deadbolt isn't allowed to check \(model.deniedBrowsers.joined(separator: ", ")), so it's closed during blocks.")
                }
                Button("Open Automation settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                .buttonStyle(PrintButton(kind: .plain))
                .padding(.top, 14)
            }

            TaskModeSettingsCard()

            Card {
                CardHeader("How blocks stay locked")
                VStack(alignment: .leading, spacing: 9) {
                    Fact("The timer ignores the system clock. Restarting resumes the block, and time while the Mac is off doesn't count.")
                    Fact("Quitting this app does nothing. The root helper does the blocking.")
                    Fact("Editing /etc/hosts gets reverted within seconds. Killing the browser watcher closes every browser.")
                    Fact("Lockdown also blocks Terminal, Activity Monitor, System Settings and code editors.")
                    Fact("An admin can still get around it in Recovery mode. For a block you truly can't break, use a Standard account and let someone else keep the admin password.")
                }
            }

            Card {
                CardHeader("Command line")
                CodeBlock(lines: [
                    "deadboltctl status",
                    "deadboltctl start 2h --site youtube.com --word minecraft",
                    "deadboltctl start-password --app com.hnc.Discord",
                    "deadboltctl start 2h --task \"study for my physics exams\"",
                    "deadboltctl unlock",
                ])
            }

            Card {
                CardHeader("Uninstall", caption: "Run this from the project folder. It refuses while a block is running.")
                CodeBlock(lines: ["sudo ./uninstall.sh"])
            }

            Text("Deadbolt 1.1").font(Typo.mono(11, .medium)).foregroundStyle(Ink.faint).frame(maxWidth: .infinity)
        }
    }
}

struct StatusRow: View {
    let title: String
    let detail: String
    let ok: Bool
    let okText: String
    var badText = ""
    var neutral = false

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(neutral ? Ink.faint : (ok ? Ink.green : Ink.red)).frame(width: 7, height: 7)
                Text(ok ? okText : badText).font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(neutral ? Ink.muted : (ok ? Ink.cream : Ink.red))
            }
        }
        .padding(.vertical, 11)
    }
}

struct Fact: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Rectangle().fill(Ink.red).frame(width: 5, height: 5).offset(y: -2)
            Text(text).font(.system(size: 13)).foregroundStyle(Ink.cream.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CodeBlock: View {
    let lines: [String]
    @State private var copied = false
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(Typo.mono(12.5, .regular)).textSelection(.enabled)
                }
            }
            Spacer()
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .buttonStyle(PrintButton(kind: .quiet))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.face))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
    }
}
