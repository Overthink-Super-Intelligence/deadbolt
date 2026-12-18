import DeadboltCore
import SwiftUI

struct BlocksPage: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageHeader(title: "Blocks", subtitle: "Named sets of apps, websites and words. Start one here or from the dashboard.") {
                Button { model.newBlock() } label: { Label("New block", systemImage: "plus") }
                    .buttonStyle(PrintButton(kind: .primary))
            }

            if model.blocks.isEmpty {
                Card {
                    EmptyState(icon: "lock.shield", title: "No blocks yet",
                               message: "Make one for each kind of focus — “Deep work”, “Exams”, “No games”.")
                    Button("New block…") { model.newBlock() }.buttonStyle(PrintButton(kind: .primary))
                        .frame(maxWidth: .infinity).padding(.bottom, 8)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                    ForEach(model.blocks) { block in BlockCard(block: block) }
                }
            }
        }
    }
}

struct BlockCard: View {
    @EnvironmentObject var model: Model
    let block: BlockSet
    @State private var confirmDelete = false
    @State private var hovering = false

    var body: some View {
        let running = model.isRunning(block)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(block.name).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Spacer()
                if running { Badge(text: "Running", color: Ink.red) }
                Menu {
                    Button("Edit…") { model.edit(block) }
                    Button("Duplicate") { model.duplicate(block) }
                    Divider()
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .disabled(running)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.muted)
                        .frame(width: 24, height: 20).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Ink.muted)
            }
            Text(block.summary).font(.system(size: 12.5)).foregroundStyle(Ink.muted).padding(.top, 4)

            FlowLayout(spacing: 5) {
                ForEach(Array(block.preview.prefix(7).enumerated()), id: \.offset) { _, item in MiniChip(text: item) }
                if block.preview.count > 7 { MiniChip(text: "+\(block.preview.count - 7) more") }
            }
            .padding(.top, 14)
            .frame(minHeight: 56, alignment: .topLeading)

            Spacer(minLength: 16)
            HStack(spacing: 8) {
                Button("Start…") { model.starting = block }
                    .buttonStyle(PrintButton(kind: .selected))
                    .disabled(model.isActive || !model.helperInstalled || block.isEmpty)
                Button("Edit") { model.edit(block) }.buttonStyle(PrintButton(kind: .plain))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(running ? Ink.red.opacity(0.7) : (hovering ? Ink.cream.opacity(0.22) : Ink.line), lineWidth: 1))
        .onHover { hovering = $0 }
        .alert("Delete “\(block.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(block) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This only removes the saved block. A block that's already running keeps running.")
        }
    }
}

// MARK: - Editor

struct BlockEditor: View {
    @EnvironmentObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @State var draft: BlockSet
    let isNew: Bool

    enum Tab: String, CaseIterable { case task = "Task", websites = "Websites", apps = "Apps", words = "Words" }
    @State private var tab: Tab = .task

    private var nameTaken: Bool {
        model.blocks.contains { $0.id != draft.id && $0.name.caseInsensitiveCompare(draft.name.trimmingCharacters(in: .whitespaces)) == .orderedSame }
    }
    private var canSave: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && !draft.isEmpty && !nameTaken }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "NEW BLOCK" : "EDIT BLOCK").font(Typo.display(32))
            InputField(placeholder: "Name, e.g. Deep work", text: $draft.name, size: 16).padding(.top, 14)
            if nameTaken { Text("You already have a block with that name.").font(.system(size: 12)).foregroundStyle(Ink.red).padding(.top, 6) }

            // Tabs
            HStack(spacing: 26) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        VStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Text(t.rawValue).font(.system(size: 14, weight: .semibold))
                                Text("\(count(t))").font(Typo.mono(11, .semibold)).foregroundStyle(Ink.faint)
                            }
                            .foregroundStyle(tab == t ? Ink.cream : Ink.muted)
                            Rectangle().fill(tab == t ? Ink.red : .clear).frame(height: 2)
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.top, 22)
            Rectangle().fill(Ink.line).frame(height: 1)

            Group {
                switch tab {
                case .task: TaskTab(draft: $draft)
                case .websites: websites
                case .apps: apps
                case .words: words
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 16)

            Toggle(isOn: $draft.lockdown) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lockdown").font(.system(size: 13.5, weight: .semibold))
                    Text("Also blocks Terminal, Activity Monitor, System Settings and code editors, so the block can't be switched off.")
                        .font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
            }
            .toggleStyle(.switch)
            .tint(Ink.red)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Ink.panel))
            .padding(.top, 14)

            HStack(spacing: 8) {
                if !isNew && !model.isRunning(draft) {
                    Button { model.delete(draft); dismiss() } label: { Text("Delete block").foregroundStyle(Ink.red) }
                        .buttonStyle(PrintButton(kind: .quiet))
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(PrintButton(kind: .plain)).keyboardShortcut(.cancelAction)
                Button(isNew ? "Create block" : "Save") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                    model.save(draft)
                    dismiss()
                }
                .buttonStyle(PrintButton(kind: .selected))
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(30)
        .frame(width: 640, height: 640)
        .background(Grain())
        .background(Ink.bg)
        .foregroundStyle(Ink.cream)
        .preferredColorScheme(.dark)
    }

    private func count(_ t: Tab) -> Int {
        switch t {
        case .task: draft.hasTask ? 1 : 0
        case .websites: draft.sites.count
        case .apps: draft.apps.count
        case .words: draft.keywords.count
        }
    }

    private var websites: some View {
        VStack(alignment: .leading, spacing: 12) {
            AddField(placeholder: "Add a website, e.g. youtube.com") { text in
                guard let d = Blocklist.normalizeDomain(text) else { return false }
                if !draft.sites.contains(d) { draft.sites.append(d) }
                return true
            }
            Text("Subdomains are blocked too: youtube.com also blocks m.youtube.com.").font(.system(size: 12)).foregroundStyle(Ink.muted)
            ItemList(items: draft.sites, empty: "No websites yet.") { i in draft.sites.remove(at: i) } row: { site in
                HStack(spacing: 10) {
                    Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(Ink.faint).frame(width: 20)
                    Text(site).font(.system(size: 13.5))
                }
            }
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { for item in model.pickApps() where !draft.apps.contains(item) { draft.apps.append(item) } } label: {
                    Label("Choose apps…", systemImage: "plus")
                }
                .buttonStyle(PrintButton(kind: .plain))
                Text("Blocked apps are closed the moment they open.").font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
            ItemList(items: draft.apps, empty: "No apps yet.") { i in draft.apps.remove(at: i) } row: { app in
                HStack(spacing: 10) {
                    AppIcon(key: app.key)
                    Text(app.name).font(.system(size: 13.5))
                }
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            AddField(placeholder: "Add a word or phrase, e.g. minecraft") { text in
                let w = text.trimmingCharacters(in: .whitespaces).lowercased()
                guard !w.isEmpty else { return false }
                if !draft.keywords.contains(w) { draft.keywords.append(w) }
                return true
            }
            Text("Any browser tab whose address contains one of these is blocked, including searches on Google, YouTube and Bing. Firefox and other browsers that can't be checked are closed.")
                .font(.system(size: 12)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            ItemList(items: draft.keywords, empty: "No words yet.") { i in draft.keywords.remove(at: i) } row: { word in
                HStack(spacing: 10) {
                    Image(systemName: "text.magnifyingglass").font(.system(size: 12)).foregroundStyle(Ink.faint).frame(width: 20)
                    Text(word).font(.system(size: 13.5))
                }
            }
        }
    }
}

/// Bordered, scrolling list with a remove button on each row.
struct ItemList<Item, Row: View>: View {
    let items: [Item]
    let empty: String
    let onRemove: (Int) -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if items.isEmpty {
                    Text(empty).font(.system(size: 13)).foregroundStyle(Ink.faint).frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack {
                        row(item)
                        Spacer()
                        Button { onRemove(i) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Ink.muted).help("Remove")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(i % 2 == 1 ? Ink.raised.opacity(0.35) : .clear)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Ink.panel))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
    }
}

// MARK: - Start sheet

struct StartSheet: View {
    @EnvironmentObject var model: Model
    @Environment(\.dismiss) private var dismiss
    let block: BlockSet
    @State private var password = ""
    @State private var confirm = ""

    private var ready: Bool {
        model.passwordMode ? (password.count >= minPasswordLength && password == confirm) : model.durationSeconds >= 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow("Start block")
            Text(block.name.uppercased()).font(Typo.display(34)).padding(.top, 4)
            Text(block.summary).font(.system(size: 13)).foregroundStyle(Ink.muted)
            if block.hasTask {
                TaskStartNote(task: block.task ?? "").padding(.top, 14)
            }

            Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 20)

            Eyebrow("Ends")
            Segmented(options: [(false, "After a set time"), (true, "When a password is entered")], selection: $model.passwordMode)
                .padding(.top, 10)

            Group {
                if model.passwordMode {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Best if someone else types it, so you don't know it. If it's forgotten, there's no way to unlock early. Wrong guesses make you wait longer each time.")
                            .font(.system(size: 12.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                        PasswordField(placeholder: "Password (at least \(minPasswordLength) characters)", text: $password)
                        PasswordField(placeholder: "Type it again", text: $confirm)
                        if !confirm.isEmpty && confirm != password {
                            Text("Those don't match.").font(.system(size: 12)).foregroundStyle(Ink.red)
                        }
                    }
                } else {
                    DurationPicker(hours: $model.hours, minutes: $model.minutes)
                }
            }
            .padding(.top, 18)
            .frame(minHeight: 150, alignment: .top)

            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(Ink.red)
                Text(model.passwordMode
                     ? "Only the password ends this block. Quitting the app or restarting won't."
                     : "There's no stop button. Quitting the app, restarting or changing the clock won't end it early.")
                    .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.red.opacity(0.1)))
            .padding(.top, 18)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(PrintButton(kind: .plain)).keyboardShortcut(.cancelAction)
                Button(model.passwordMode ? "Lock until password" : "Start \(formatDuration(model.durationSeconds)) block") {
                    if model.passwordMode { model.startPassword(block, password: password) } else { model.start(block) }
                    dismiss()
                }
                .buttonStyle(PrintButton(kind: .primary, large: true))
                .disabled(!ready)
            }
            .padding(.top, 22)
        }
        .padding(30)
        .frame(width: 560)
        .background(Grain())
        .background(Ink.bg)
        .foregroundStyle(Ink.cream)
        .preferredColorScheme(.dark)
    }
}
