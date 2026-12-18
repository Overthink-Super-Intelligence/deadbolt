import AppKit
import DeadboltCore
import SwiftUI

// MARK: - Palette (the icon's inks, printed on black)

enum Ink {
    static let bg = Color(hex: 0x171513)        // page
    static let sidebar = Color(hex: 0x11100E)   // sidebar
    static let panel = Color(hex: 0x1E1B19)     // cards
    static let raised = Color(hex: 0x282522)    // fields, chips, rows
    static let face = Color(hex: 0x100E0D)      // dial face
    static let cream = Color(hex: 0xEFE5CF)     // main ink
    static let muted = Color(hex: 0xEFE5CF).opacity(0.52)
    static let faint = Color(hex: 0xEFE5CF).opacity(0.28)
    static let line = Color(hex: 0xEFE5CF).opacity(0.10)
    static let red = Color(hex: 0xE5432A)
    static let redShadow = Color(hex: 0x7A2214)
    static let green = Color(hex: 0x8FB46A)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Type

enum Typo {
    /// Page titles: compressed, heavy, uppercase — like a printed poster headline.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.compressed) }
    static let label = Font.system(size: 10.5, weight: .heavy)
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

/// Small tracked uppercase label ("ACTIVE BLOCK").
struct Eyebrow: View {
    let text: String
    var color: Color = Ink.muted
    init(_ text: String, color: Color = Ink.muted) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased()).font(Typo.label).tracking(2).foregroundStyle(color)
    }
}

// MARK: - Buttons

/// Flat button with a hard, unblurred offset shadow — like a misprinted second ink.
struct PrintButton: ButtonStyle {
    enum Kind { case primary, plain, selected, quiet }
    var kind: Kind = .plain
    var large = false
    var wide = false
    var square = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shadowOffset: CGFloat = pressed || !isEnabled || kind == .quiet ? 0 : (large ? 4 : 3)
        let fill: Color = switch kind {
        case .primary: Ink.red
        case .selected: Ink.cream
        case .plain: Ink.raised
        case .quiet: .clear
        }
        let text: Color = kind == .selected ? Ink.bg : (kind == .quiet ? Ink.muted : Ink.cream)
        let shadow: Color = kind == .primary ? Ink.redShadow : (kind == .quiet ? .clear : .black)
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)

        configuration.label
            .font(.system(size: large ? 15 : 13, weight: large ? .heavy : .semibold))
            .foregroundStyle(text)
            .padding(.horizontal, square ? 0 : (large ? 20 : 13))
            .padding(.vertical, square ? 0 : (large ? 12 : 7))
            .frame(width: square ? 30 : nil, height: square ? 30 : nil)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(kind == .plain ? Ink.line : .clear, lineWidth: 1))
            .background(shape.fill(shadow).offset(x: shadowOffset, y: shadowOffset))
            .offset(x: pressed && kind != .quiet ? 2 : 0, y: pressed && kind != .quiet ? 2 : 0)
            .opacity(isEnabled ? (pressed && kind == .quiet ? 0.6 : 1) : 0.35)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

// MARK: - Layout pieces

struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.uppercased()).font(Typo.display(40)).foregroundStyle(Ink.cream)
                if let subtitle {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 20)
            trailing.fixedSize()
        }
        .padding(.bottom, 4)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 22
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
    }
}

/// Heading inside a card: tracked label, hairline, optional trailing control.
struct CardHeader<Trailing: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Eyebrow(title)
                Rectangle().fill(Ink.line).frame(height: 1)
                trailing
            }
            if let caption {
                Text(caption).font(.system(size: 12.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 14)
    }
}

extension CardHeader where Trailing == EmptyView {
    init(_ title: String, caption: String? = nil) { self.init(title: title, caption: caption) { EmptyView() } }
}

struct StatTile: View {
    let title: String
    let value: String
    var caption: String?
    var accent = false
    var body: some View {
        Card(padding: 18) {
            Eyebrow(title)
            Text(value).font(Typo.mono(28)).foregroundStyle(accent ? Ink.red : Ink.cream)
                .padding(.top, 10).lineLimit(1).minimumScaleFactor(0.6)
            if let caption { Text(caption).font(.system(size: 11.5)).foregroundStyle(Ink.muted).lineLimit(1).padding(.top, 2) }
        }
    }
}

struct Badge: View {
    let text: String
    var color: Color = Ink.muted
    var body: some View {
        Text(text.uppercased()).font(.system(size: 9.5, weight: .heavy)).tracking(1.4).lineLimit(1).fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.6), lineWidth: 1))
    }
}

struct Notice: View {
    let text: String
    var action: (title: String, run: () -> Void)?
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Rectangle().fill(Ink.red).frame(width: 3)
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.red).font(.system(size: 12))
            Text(.init(text)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
            Spacer(minLength: 0)
            if let action { Button(action.title, action: action.run).buttonStyle(PrintButton(kind: .plain)).padding(.trailing, 12) }
        }
        .background(Ink.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.red.opacity(0.35), lineWidth: 1))
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(Ink.faint).padding(.bottom, 4)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message).font(.system(size: 12.5)).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}

// MARK: - Inputs

private struct FieldChrome: ViewModifier {
    var focused: Bool
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.raised))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(focused ? Ink.cream.opacity(0.55) : Ink.line, lineWidth: 1))
    }
}

struct InputField: View {
    let placeholder: String
    @Binding var text: String
    var size: CGFloat = 14
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Ink.faint))
            .font(.system(size: size))
            .focused($focused)
            .onSubmit(onSubmit)
            .modifier(FieldChrome(focused: focused))
    }
}

struct PasswordField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(Ink.faint))
            .font(Typo.mono(14, .regular))
            .focused($focused)
            .onSubmit(onSubmit)
            .modifier(FieldChrome(focused: focused))
    }
}

/// Text field + Add button. `onAdd` returns false to keep the text (invalid input).
struct AddField: View {
    let placeholder: String
    let onAdd: (String) -> Bool
    @State private var text = ""
    var body: some View {
        HStack(spacing: 8) {
            InputField(placeholder: placeholder, text: $text, onSubmit: add)
            Button("Add", action: add).buttonStyle(PrintButton(kind: .plain))
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
    private func add() { if onAdd(text) { text = "" } }
}

/// A row of mutually exclusive options drawn as print buttons.
struct Segmented<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.0) { value, label in
                Button(label) { selection = value }
                    .buttonStyle(PrintButton(kind: selection == value ? .selected : .plain))
            }
        }
    }
}

struct DurationPicker: View {
    @Binding var hours: Int
    @Binding var minutes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 24) {
                part(value: $hours, unit: "h", range: 0...72, step: 1)
                part(value: $minutes, unit: "m", range: 0...55, step: 5)
            }
            HStack(spacing: 6) {
                ForEach([(25, "25m"), (60, "1h"), (120, "2h"), (240, "4h"), (480, "8h")], id: \.0) { mins, label in
                    Button(label) { hours = mins / 60; minutes = mins % 60 }
                        .buttonStyle(PrintButton(kind: hours * 60 + minutes == mins ? .selected : .plain))
                }
            }
        }
    }

    private func part(value: Binding<Int>, unit: String, range: ClosedRange<Int>, step: Int) -> some View {
        HStack(spacing: 10) {
            Button { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) } label: { Image(systemName: "minus") }
                .buttonStyle(PrintButton(kind: .plain, square: true))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(unit == "m" ? String(format: "%02d", value.wrappedValue) : "\(value.wrappedValue)")
                    .font(Typo.mono(40)).contentTransition(.numericText())
                Text(unit).font(Typo.mono(17)).foregroundStyle(Ink.muted)
            }
            .frame(minWidth: unit == "h" ? 62 : 76)
            Button { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) } label: { Image(systemName: "plus") }
                .buttonStyle(PrintButton(kind: .plain, square: true))
        }
        .animation(.snappy(duration: 0.2), value: value.wrappedValue)
    }
}

struct AppIcon: View {
    let key: String
    var size: CGFloat = 20
    var body: some View {
        if let img = Model.icon(forAppKey: key) {
            Image(nsImage: img).resizable().frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: 5).fill(Ink.raised).frame(width: size, height: size)
                .overlay(Image(systemName: "app").font(.system(size: size * 0.5)).foregroundStyle(Ink.faint))
        }
    }
}

/// Small preview chip on block cards.
struct MiniChip: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(Ink.raised))
            .overlay(Capsule().strokeBorder(Ink.line, lineWidth: 1))
    }
}

// MARK: - Formatting

func formatHours(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m < 60 { return "\(m)m" }
    return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
}

func relativeDay(_ date: Date) -> String {
    let cal = Calendar.current
    let time = date.formatted(date: .omitted, time: .shortened)
    if cal.isDateInToday(date) { return "Today, \(time)" }
    if cal.isDateInYesterday(date) { return "Yesterday, \(time)" }
    return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", " + time
}
