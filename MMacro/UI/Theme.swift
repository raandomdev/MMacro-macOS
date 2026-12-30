import AppKit
import SwiftUI

/// The Tk window's colours.
enum Theme {
    static let bg = NSColor(srgbRed: 0x10 / 255, green: 0x11 / 255, blue: 0x16 / 255, alpha: 1)
    static let panel = NSColor(srgbRed: 0x16 / 255, green: 0x18 / 255, blue: 0x1f / 255, alpha: 1)
    static let sunk = NSColor(srgbRed: 0x0c / 255, green: 0x0d / 255, blue: 0x11 / 255, alpha: 1)
    static let edge = NSColor(srgbRed: 0x27 / 255, green: 0x2b / 255, blue: 0x36 / 255, alpha: 1)
    static let text = NSColor(srgbRed: 0xe6 / 255, green: 0xe8 / 255, blue: 0xf0 / 255, alpha: 1)
    static let dim = NSColor(srgbRed: 0x76 / 255, green: 0x7d / 255, blue: 0x92 / 255, alpha: 1)
    static let accent = NSColor(srgbRed: 0xaa / 255, green: 0xaa / 255, blue: 0xff / 255, alpha: 1)
    static let good = NSColor(srgbRed: 0x7e / 255, green: 0xe0 / 255, blue: 0x8a / 255, alpha: 1)
    static let bad = NSColor(srgbRed: 0xef / 255, green: 0x6b / 255, blue: 0x6b / 255, alpha: 1)

    static var Bg: Color { Color(nsColor: bg) }
    static var Panel: Color { Color(nsColor: panel) }
    static var Sunk: Color { Color(nsColor: sunk) }
    static var Edge: Color { Color(nsColor: edge) }
    static var Text: Color { Color(nsColor: text) }
    static var Dim: Color { Color(nsColor: dim) }
    static var Accent: Color { Color(nsColor: accent) }
    static var Good: Color { Color(nsColor: good) }
    static var Bad: Color { Color(nsColor: bad) }

    /// Liquid Glass is there from macOS 26 (Tahoe).
    static var hasGlass: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

// MARK: - Liquid Glass on Tahoe and later, materials before it

/// A card: Liquid Glass on macOS 26+, a frosted material panel on macOS 14 and 15.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 18
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            if let t = tint {
                content.glassEffect(.regular.tint(t.opacity(0.18)), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .background(Theme.Panel.opacity(0.55), in: shape)
                .overlay(shape.strokeBorder(Theme.Edge, lineWidth: 1))
        }
    }
}

/// A pill or chip.
struct GlassCapsule: ViewModifier {
    var tint: Color? = nil
    var interactive = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let g: Glass = tint.map { Glass.regular.tint($0.opacity(0.35)) } ?? .regular
            content.glassEffect(interactive ? g.interactive() : g, in: Capsule())
        } else {
            content
                .background(.thinMaterial, in: Capsule())
                .background((tint ?? Theme.Sunk).opacity(tint == nil ? 0.6 : 0.25), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Edge, lineWidth: 1))
        }
    }
}

/// Buttons: the glass styles on macOS 26+, bordered ones before.
struct GlassButton: ViewModifier {
    var prominent = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

/// Groups glass shapes so they blend and morph together on macOS 26+.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

extension View {
    func glassCard(radius: CGFloat = 18, tint: Color? = nil) -> some View { modifier(GlassCard(radius: radius, tint: tint)) }
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassCapsule(tint: tint, interactive: interactive))
    }
    func glassButton(prominent: Bool = false) -> some View { modifier(GlassButton(prominent: prominent)) }
}

/// A frosted backdrop for the whole window (an NSVisualEffectView).
struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - rows

/// Label and hint on the left, control on the right (app.py's _row).
struct SettingRow<Control: View>: View {
    let title: String
    var hint: String = ""
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                if !hint.isEmpty {
                    Text(hint).font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }
}

/// A switch row bound to a setting.
struct ToggleRow: View {
    let title: String
    var hint: String = ""
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, hint: hint) {
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(Theme.Accent)
        }
    }
}

/// A number box row.
struct FieldRow: View {
    let title: String
    var hint: String = ""
    @Binding var text: String
    var width: CGFloat = 70
    var disabled = false

    var body: some View {
        SettingRow(title: title, hint: hint) {
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .font(.system(size: 13, design: .monospaced))
                .frame(width: width)
                .disabled(disabled)
        }
    }
}

struct Rule: View {
    var body: some View { Divider().overlay(Theme.Edge).padding(.horizontal, 18) }
}

/// A card of rows, with an optional title over them.
struct Card<Content: View>: View {
    var title = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !title.isEmpty {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Text)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
            }
            content()
        }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
    }
}

/// A small text field with a label above (webhook, server link, Discord id).
struct LabelledField: View {
    let title: String
    let hint: String
    @Binding var text: String
    var secure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
            Group {
                if secure {
                    SecureField("", text: $text)
                } else {
                    TextField("", text: $text)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
            Text(hint).font(.system(size: 11)).foregroundStyle(Theme.Dim)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }
}

/// A checkbox chip (biomes, merchants).
struct CheckChip: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { Text(title).font(.system(size: 12)) }
            .toggleStyle(.checkbox)
    }
}
