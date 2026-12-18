import AppKit
import DeadboltCore
import SwiftUI

@main
struct DeadboltApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup("Deadbolt") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 960, idealWidth: 1080, minHeight: 660, idealHeight: 760)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Block…") { model.page = .blocks; model.newBlock() }.keyboardShortcut("n")
            }
            CommandMenu("Go") {
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { i, page in
                    Button(page.title) { model.page = page }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct RootView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Rectangle().fill(Ink.line).frame(width: 1)
            ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id("top")
                VStack(alignment: .leading, spacing: 22) {
                    if let error = model.error { Notice(text: error) }
                    switch model.page {
                    case .dashboard: DashboardPage()
                    case .blocks: BlocksPage()
                    case .statistics: StatisticsPage()
                    case .settings: SettingsPage()
                    }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.top, 46)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            // Every page opens at the top, whatever had keyboard focus.
            .onChange(of: model.page) { _ in proxy.scrollTo("top", anchor: .top) }
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { proxy.scrollTo("top", anchor: .top) } }
            }
            .background(Grain().ignoresSafeArea())
            .background(Ink.bg)
        }
        .ignoresSafeArea()
        .foregroundStyle(Ink.cream)
        .tint(Ink.red)
        .sheet(item: $model.editing) { block in BlockEditor(draft: block, isNew: model.editingIsNew) }
        .sheet(item: $model.starting) { block in StartSheet(block: block) }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                // The real app icon, so the sidebar and the Dock always match.
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: 38, height: 38).padding(.horizontal, -4)
                AsciiWordmark()
            }
            .padding(.horizontal, 20)
            .padding(.top, 50)
            .padding(.bottom, 30)

            ForEach(Page.allCases) { page in SidebarItem(page: page) }

            Spacer()
            StatusPanel().padding(12)
        }
        .frame(width: 216)
        .background(Ink.sidebar)
    }
}

struct SidebarItem: View {
    @EnvironmentObject var model: Model
    let page: Page
    @State private var hovering = false

    var body: some View {
        let selected = model.page == page
        Button { model.page = page } label: {
            HStack(spacing: 11) {
                Image(systemName: page.icon).font(.system(size: 13, weight: .semibold)).frame(width: 18)
                Text(page.title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if page == .blocks, !model.blocks.isEmpty {
                    Text("\(model.blocks.count)").font(Typo.mono(11, .semibold)).foregroundStyle(Ink.faint)
                }
            }
            .foregroundStyle(selected ? Ink.cream : Ink.muted)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Ink.raised : (hovering ? Ink.raised.opacity(0.45) : .clear)))
            .overlay(alignment: .leading) {
                if selected { RoundedRectangle(cornerRadius: 2).fill(Ink.red).frame(width: 3, height: 18).offset(x: -1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, 10)
    }
}

/// Bottom of the sidebar: what's happening right now.
struct StatusPanel: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = model.state, s.active {
                HStack(spacing: 7) { Pulse(color: Ink.red); Eyebrow("Block running", color: Ink.red) }
                Text(s.blockName ?? "Block").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(s.mode == .password ? "Until the password" : "\(formatDuration(s.remainingSeconds)) left")
                    .font(Typo.mono(12, .medium)).foregroundStyle(Ink.muted)
            } else if !model.helperInstalled {
                HStack(spacing: 7) { Circle().fill(Ink.red).frame(width: 7, height: 7); Eyebrow("Not installed", color: Ink.red) }
                Text("Run sudo ./install.sh").font(Typo.mono(11.5, .medium)).foregroundStyle(Ink.muted)
            } else {
                HStack(spacing: 7) { Circle().fill(Ink.green).frame(width: 7, height: 7); Eyebrow("Ready") }
                Text("Nothing is blocked").font(.system(size: 12.5)).foregroundStyle(Ink.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Ink.panel))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.page = .dashboard }
    }
}

struct Pulse: View {
    let color: Color
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .overlay(Circle().stroke(color.opacity(0.6), lineWidth: 1).scaleEffect(on ? 2.4 : 1).opacity(on ? 0 : 1))
            .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true } }
    }
}
