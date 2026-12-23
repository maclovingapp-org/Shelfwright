import SwiftUI

// Shelfwright's controls. Native roles, labels and keyboard behaviour; Shelfwright's look.

// MARK: Buttons

enum ButtonKind { case primary, secondary, quiet, destructive }

struct SWButtonStyle: ButtonStyle {
    var kind: ButtonKind = .secondary
    var compact = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.textScale) private var scale
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sw(.control, scale: scale))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? Space.s : Space.m)
            .frame(minHeight: compact ? 24 : 28)
            .background {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(fill(pressed: configuration.isPressed))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .strokeBorder(outline, lineWidth: Stroke.control)
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: Radius.control + 2, style: .continuous)
                        .strokeBorder(Palette.focus, lineWidth: Stroke.focus)
                        .padding(-3)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: Palette.onAccent
        case .secondary: Palette.ink
        case .quiet: hovering ? Palette.ink : Palette.ink2
        case .destructive: Palette.dangerText
        }
    }

    private func fill(pressed: Bool) -> Color {
        switch kind {
        case .primary: pressed ? Palette.accent.opacity(0.82) : Palette.accent
        case .secondary, .destructive: pressed ? Palette.hover : (hovering ? Palette.hover.opacity(0.6) : Palette.card)
        case .quiet: pressed ? Palette.hover : (hovering ? Palette.hover.opacity(0.7) : .clear)
        }
    }

    private var outline: Color {
        switch kind {
        case .primary: .clear
        case .secondary: Palette.control
        case .quiet: .clear
        case .destructive: Palette.dangerText.opacity(0.8)
        }
    }
}

extension ButtonStyle where Self == SWButtonStyle {
    static var swPrimary: SWButtonStyle { SWButtonStyle(kind: .primary) }
    static var swSecondary: SWButtonStyle { SWButtonStyle(kind: .secondary) }
    static var swQuiet: SWButtonStyle { SWButtonStyle(kind: .quiet) }
    static var swDestructive: SWButtonStyle { SWButtonStyle(kind: .destructive) }
}

/// A square icon button with a glyph; `isOn` shows a toggled state.
struct SWIconButtonStyle: ButtonStyle {
    var isOn = false
    var size: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isOn ? Palette.accentText : (hovering ? Palette.ink : Palette.ink2))
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(configuration.isPressed ? Palette.hover : (isOn ? Palette.selectedRow : (hovering ? Palette.hover.opacity(0.7) : .clear)))
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: Radius.control + 2, style: .continuous)
                        .strokeBorder(Palette.focus, lineWidth: Stroke.focus).padding(-2)
                }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct IconButton: View {
    let glyph: Glyph
    let label: String
    var isOn = false
    var size: CGFloat = 28
    let action: () -> Void

    var body: some View {
        Button(action: action) { GlyphView(glyph, size: 16) }
            .buttonStyle(SWIconButtonStyle(isOn: isOn, size: size))
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(label)
    }
}

/// A button showing a glyph and a title.
struct GlyphLabel: View {
    let glyph: Glyph
    let title: String
    var body: some View {
        HStack(spacing: Space.xs + 2) {
            GlyphView(glyph, size: 14)
            Text(title)
        }
    }
}

// MARK: Fields

struct SWFieldModifier: ViewModifier {
    @FocusState private var focused: Bool
    @Environment(\.textScale) private var scale
    var style: TypeStyle = .body

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.sw(style, scale: scale))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(Palette.field))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                    .strokeBorder(focused ? Palette.focus : Palette.control, lineWidth: focused ? Stroke.focus : Stroke.control)
            }
            .focused($focused)
            .focusEffectDisabled()
    }
}

extension View {
    func swField(_ style: TypeStyle = .body) -> some View { modifier(SWFieldModifier(style: style)) }
}

// MARK: Segmented

struct SWSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String, glyph: Glyph?)]
    @Binding var selection: Value
    var label: String
    @Environment(\.textScale) private var scale

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: Space.xs + 1) {
                        if let glyph = option.glyph { GlyphView(glyph, size: 14) }
                        if !option.title.isEmpty { Text(option.title).font(.sw(.control, scale: scale)) }
                    }
                    .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                    .padding(.horizontal, Space.s + 2)
                    .frame(minHeight: 26)
                    .background(selected ? Palette.card : .clear)
                    .overlay(alignment: .bottom) {
                        if selected { Rectangle().fill(Palette.accent).frame(height: 2) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title.isEmpty ? String(describing: option.value) : option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                if index < options.count - 1 { Rectangle().fill(Palette.control.opacity(0.6)).frame(width: 1) }
            }
        }
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.control, lineWidth: Stroke.control))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: Switch and check box

struct SWSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(Motion.animation(Motion.quick, reduceMotion: reduceMotion)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: Space.s) {
                configuration.label
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: Space.s)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Palette.accent : Palette.field)
                    Capsule().strokeBorder(configuration.isOn ? Palette.accent : Palette.control, lineWidth: Stroke.control)
                    Circle().fill(configuration.isOn ? Palette.onAccent : Palette.control).frame(width: 12, height: 12).padding(3)
                }
                .frame(width: 32, height: 18)
                .overlay {
                    if isFocused { Capsule().strokeBorder(Palette.focus, lineWidth: Stroke.focus).padding(-3) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct SWCheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(configuration.isOn ? Palette.accent : Palette.field)
                    RoundedRectangle(cornerRadius: 3).strokeBorder(configuration.isOn ? Palette.accent : Palette.control, lineWidth: Stroke.control)
                    if configuration.isOn { GlyphView(.check, size: 11, color: Palette.onAccent) }
                }
                .frame(width: 15, height: 15)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                .overlay {
                    if isFocused { RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.focus, lineWidth: Stroke.focus).padding(-3) }
                }
                configuration.label.foregroundStyle(Palette.ink)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: Rating

struct RatingControl: View {
    @Binding var rating: Int
    var size: CGFloat = 14
    var editable = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { star in
                let filled = star <= rating
                GlyphView(filled ? .starFilled : .star, size: size, color: filled ? Palette.ochreText : Palette.ink3)
                    .contentShape(Rectangle())
                    .onTapGesture { if editable { rating = rating == star ? 0 : star } }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Rating")
        .accessibilityValue(rating == 0 ? "None" : "\(rating) of 5 stars")
        .accessibilityAdjustableAction { direction in
            guard editable else { return }
            switch direction {
            case .increment: rating = min(5, rating + 1)
            case .decrement: rating = max(0, rating - 1)
            @unknown default: break
            }
        }
    }
}

// MARK: Progress and status

struct ProgressLine: View {
    let value: Double?
    var color: Color = Palette.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.rule)
                if let value {
                    Capsule().fill(color).frame(width: max(3, geo.size.width * min(1, max(0, value))))
                } else {
                    IndeterminateBar(color: color, width: geo.size.width)
                }
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(value.map { "\(Int($0 * 100)) percent" } ?? "Working")
    }
}

private struct IndeterminateBar: View {
    let color: Color
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    var body: some View {
        Capsule().fill(color)
            .frame(width: width * 0.3)
            .offset(x: reduceMotion ? width * 0.35 : phase * width * 0.7)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { phase = 1 }
            }
    }
}

/// A thin hairline.
struct Rule: View {
    var color: Color = Palette.rule
    var vertical = false
    var body: some View {
        Rectangle().fill(color).frame(width: vertical ? Stroke.hairline : nil, height: vertical ? nil : Stroke.hairline)
    }
}

// MARK: Sheets

/// A sheet in Shelfwright's look: a title, content, and footer buttons on the right.
struct SWSheet<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).swFont(.cardTitle).foregroundStyle(Palette.ink)
                if let subtitle { Text(subtitle).swFont(.caption).foregroundStyle(Palette.ink2) }
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.m)
            Rule()
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            Rule()
            HStack(spacing: Space.s) {
                Spacer()
                footer
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.m)
        }
        .background(Palette.card)
        .foregroundStyle(Palette.ink)
    }
}

/// A notice inside a panel: a glyph, a sentence, and optional actions.
struct Notice<Actions: View>: View {
    let glyph: Glyph
    let text: String
    var tint: Color = Palette.ink2
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                GlyphView(glyph, size: 15, color: tint)
                Text(text).swFont(.caption).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) { actions }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.hover.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
    }
}

extension Notice where Actions == EmptyView {
    init(glyph: Glyph, text: String, tint: Color = Palette.ink2) {
        self.glyph = glyph
        self.text = text
        self.tint = tint
        actions = EmptyView()
    }
}

/// A pull-down menu button with Shelfwright's label; the menu itself is the system's.
struct SWMenuButton<Content: View>: View {
    let title: String
    var glyph: Glyph? = nil
    @ViewBuilder var content: Content
    @Environment(\.textScale) private var scale

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: Space.xs + 1) {
                if let glyph { GlyphView(glyph, size: 14) }
                if !title.isEmpty { Text(title).font(.sw(.control, scale: scale)) }
                GlyphView(.chevronDown, size: 10)
            }
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, Space.s)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title.isEmpty ? "Menu" : title)
    }
}
