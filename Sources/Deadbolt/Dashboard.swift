import DeadboltCore
import SwiftUI

struct DashboardPage: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageHeader(title: "Dashboard", subtitle: Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))

            if !model.helperInstalled {
                Notice(text: "The blocking helper isn't installed. In Terminal, run `sudo ./install.sh` from the project folder.")
            } else if model.isActive && model.state?.blocklist.hasTask == true && !model.taskProblems.isEmpty {
                Notice(text: "Task mode can't check everything, so AI chats\(model.modelProblem == nil ? "" : " and videos") are blocked outright: "
                       + model.taskProblems.joined(separator: "; ") + ".",
                       action: ("How to fix", { model.page = .settings }))
            } else if !model.deniedBrowsers.isEmpty && model.isActive {
                Notice(text: "Deadbolt isn't allowed to check \(model.deniedBrowsers.joined(separator: ", ")), so it gets closed during blocks.",
                       action: ("Fix in Settings", { model.page = .settings }))
            }

            if let state = model.state, state.active {
                ActiveBlockCard(state: state)
                StricterCard(state: state)
            } else {
                QuickStartCard()
            }

            TodayTiles()
            RecentSessionsCard()
        }
    }
}

// MARK: - Active block

struct ActiveBlockCard: View {
    @EnvironmentObject var model: Model
    let state: BlockState
    @State private var password = ""

    var body: some View {
        Card(padding: 28) {
            HStack(alignment: .center, spacing: 36) {
                LockDial(fraction: state.fractionLeft)
                    .frame(width: 150, height: 208)
                    .animation(.linear(duration: 1), value: state.remainingSeconds)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) { Pulse(color: Ink.red); Eyebrow("Active block", color: Ink.red) }
                    Text(state.blockName ?? "Block").font(.system(size: 22, weight: .bold)).padding(.top, 8)
                    if let task = state.blocklist.task {
                        Text("Task: \(task)").font(.system(size: 13)).foregroundStyle(Ink.cream.opacity(0.8))
                            .lineLimit(2).padding(.top, 2)
                    }

                    if state.mode == .password {
                        Text("LOCKED").font(Typo.mono(54)).padding(.top, 6)
                        Text("Until the password is entered · \(formatHours(state.lockedSeconds)) so far")
                            .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    } else {
                        Text(formatDuration(state.remainingSeconds))
                            .font(Typo.mono(54)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.snappy, value: Int(state.remainingSeconds))
                            .padding(.top, 6)
                        Text("Ends at \(Date().addingTimeInterval(state.remainingSeconds).formatted(date: .omitted, time: .shortened))"
                             + (state.startedAt.map { " · started \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
                            .font(.system(size: 13)).foregroundStyle(Ink.muted)
                    }

                    HStack(spacing: 6) {
                        let l = state.blocklist
                        let apps = l.apps.filter { !lockdownApps.contains($0) }.count
                        MiniChip(text: plural(apps, "app"))
                        MiniChip(text: plural(l.sites.count, "site"))
                        MiniChip(text: plural(l.keywords.count, "word"))
                        if l.apps.contains(where: lockdownApps.contains) { MiniChip(text: "Lockdown") }
                        if l.hasTask { MiniChip(text: "Task mode") }
                    }
                    .padding(.top, 16)

                    if state.mode == .password { unlockRow.padding(.top, 18) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var unlockRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PasswordField(placeholder: "Password", text: $password, onSubmit: unlock).frame(maxWidth: 260)
                Button("Unlock", action: unlock).buttonStyle(PrintButton(kind: .plain))
                    .disabled(password.isEmpty || state.retryWaitSeconds > 0)
            }
            if state.retryWaitSeconds > 0 {
                Text("Too many wrong guesses. Next try in \(formatDuration(state.retryWaitSeconds))")
                    .font(Typo.mono(12, .medium)).foregroundStyle(Ink.red)
            } else if let msg = model.unlockMessage {
                Text(msg).font(.system(size: 12.5)).foregroundStyle(Ink.red)
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty, state.retryWaitSeconds <= 0 else { return }
        model.unlock(password)
        password = ""
    }
}

struct StricterCard: View {
    @EnvironmentObject var model: Model
    let state: BlockState

    var body: some View {
        Card {
            CardHeader("Make it stricter", caption: "You can add to a running block. You can never take anything away.")
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if state.mode == .timer {
                        ForEach([(15, "+15 min"), (30, "+30 min"), (60, "+1 hour")], id: \.0) { mins, label in
                            Button(label) { model.extend(by: Double(mins * 60)) }.buttonStyle(PrintButton(kind: .plain))
                        }
                        Rectangle().fill(Ink.line).frame(width: 1, height: 20).padding(.horizontal, 4)
                    }
                    Button("Add apps…") {
                        let picked = model.pickApps()
                        if !picked.isEmpty { model.addToRunning(Blocklist(apps: picked.map(\.key))) }
                    }
                    .buttonStyle(PrintButton(kind: .plain))
                    if !model.blocks.isEmpty {
                        Menu {
                            ForEach(model.blocks) { b in Button(b.name) { model.addToRunning(b.blocklist) } }
                        } label: { Text("Add a block") }
                            .menuStyle(.button).buttonStyle(PrintButton(kind: .plain)).fixedSize()
                    }
                }
                HStack(spacing: 12) {
                    AddField(placeholder: "Add a website") { text in
                        guard let d = Blocklist.normalizeDomain(text) else { return false }
                        model.addToRunning(Blocklist(sites: [d])); return true
                    }
                    AddField(placeholder: "Add a word") { text in
                        let w = text.trimmingCharacters(in: .whitespaces)
                        guard !w.isEmpty else { return false }
                        model.addToRunning(Blocklist(keywords: [w])); return true
                    }
                }
            }
        }
    }
}

// MARK: - No active block

struct QuickStartCard: View {
    @EnvironmentObject var model: Model

    var body: some View {
        Card(padding: 26) {
            HStack(alignment: .top, spacing: 28) {
                LockDial(fraction: 0.7, cols: 22).frame(width: 108, height: 150).opacity(0.85)
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow("No active block")
                    Text(model.blocks.isEmpty ? "Make your first block" : "Start a block")
                        .font(.system(size: 22, weight: .bold)).padding(.top, 8)
                    Text(model.blocks.isEmpty
                         ? "A block is a named set of apps, websites and words. Once started, it can't be stopped early."
                         : "Pick one. Once it starts, it can't be stopped early.")
                        .font(.system(size: 13)).foregroundStyle(Ink.muted).padding(.top, 4)

                    if model.blocks.isEmpty {
                        Button("New block…") { model.page = .blocks; model.newBlock() }
                            .buttonStyle(PrintButton(kind: .primary)).padding(.top, 18)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(model.blocks) { block in QuickStartRow(block: block) }
                        }
                        .padding(.top, 18)
                    }
                }
            }
        }
    }
}

struct QuickStartRow: View {
    @EnvironmentObject var model: Model
    let block: BlockSet
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(block.name).font(.system(size: 14, weight: .semibold))
                Text(block.summary).font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
            Spacer()
            Button("Start") { model.starting = block }
                .buttonStyle(PrintButton(kind: hovering ? .primary : .plain))
                .disabled(!model.helperInstalled || block.isEmpty)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.raised.opacity(hovering ? 1 : 0.6)))
        .onHover { hovering = $0 }
    }
}

// MARK: - Today + recent

struct TodayTiles: View {
    @EnvironmentObject var model: Model

    var body: some View {
        let cal = Calendar.current
        let today = model.sessions.filter { cal.isDateInToday($0.start) }
        let weekStart = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: Date()))!
        let week = model.sessions.filter { $0.start >= weekStart }
        let key = History.dayKey(Date())
        let blockedToday = (model.history.blocked[key]?.values.reduce(0, +) ?? 0)
            + (model.webHistory.blocked[key]?.values.reduce(0, +) ?? 0)

        HStack(spacing: 14) {
            StatTile(title: "Focus today", value: formatHours(today.reduce(0) { $0 + $1.seconds }), caption: plural(today.count, "session"))
            StatTile(title: "Blocked today", value: "\(blockedToday)", caption: "attempts stopped")
            StatTile(title: "Last 7 days", value: formatHours(week.reduce(0) { $0 + $1.seconds }), caption: plural(week.count, "session"))
        }
    }
}

struct RecentSessionsCard: View {
    @EnvironmentObject var model: Model

    var body: some View {
        Card {
            CardHeader(title: "Recent sessions") {
                Button("All statistics") { model.page = .statistics }.buttonStyle(PrintButton(kind: .quiet))
            }
            let recent = Array(model.sessions.reversed().prefix(5))
            if recent.isEmpty {
                EmptyState(icon: "clock", title: "No sessions yet", message: "Blocks you run will show up here.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { i, s in
                        SessionRow(session: s)
                        if i < recent.count - 1 { Rectangle().fill(Ink.line).frame(height: 1) }
                    }
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: Session
    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(session.end == nil ? Ink.red : Ink.faint).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name ?? "Untitled block").font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(relativeDay(session.start) + " · " + (session.mode == .password ? "Password" : "Timer"))
                    .font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if session.end == nil { Badge(text: "Running", color: Ink.red) }
            Text(formatHours(session.seconds)).font(Typo.mono(13, .semibold)).lineLimit(1).fixedSize()
                .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.vertical, 10)
    }
}
