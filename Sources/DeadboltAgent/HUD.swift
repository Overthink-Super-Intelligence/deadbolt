import AppKit

/// A small notice at the top of the screen ("Not sent: off-task — …").
/// Doesn't take focus, so typing carries on in the app underneath.
@MainActor
final class HUD {
    static let shared = HUD()
    private var panel: NSPanel?
    private var label: NSTextField?
    private var hideWork: DispatchWorkItem?

    func show(_ text: String, seconds: Double = 5, alert: Bool = false) {
        let panel = self.panel ?? makePanel()
        label?.stringValue = text
        label?.textColor = alert ? NSColor(red: 0.95, green: 0.42, blue: 0.32, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        guard let screen = NSScreen.main, let label else { return }
        let size = label.sizeThatFits(NSSize(width: 520, height: 400))
        let frame = NSRect(x: screen.visibleFrame.midX - (size.width + 36) / 2,
                           y: screen.visibleFrame.maxY - size.height - 40,
                           width: size.width + 36, height: size.height + 22)
        panel.setFrame(frame, display: true)
        label.frame = NSRect(x: 18, y: 11, width: size.width, height: size.height)
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let bg = NSView()
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(red: 0.09, green: 0.08, blue: 0.075, alpha: 0.96).cgColor
        bg.layer?.cornerRadius = 10
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor(white: 1, alpha: 0.1).cgColor
        let l = NSTextField(wrappingLabelWithString: "")
        l.font = .systemFont(ofSize: 13, weight: .medium)
        l.preferredMaxLayoutWidth = 520
        bg.addSubview(l)
        p.contentView = bg
        panel = p
        label = l
        return p
    }
}
