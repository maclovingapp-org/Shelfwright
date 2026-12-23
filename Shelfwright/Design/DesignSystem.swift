import AppKit
import CoreText
import SwiftUI

// Shelfwright's design tokens: colour roles, type, spacing, radii and motion. Views use these and
// never literals. docs/design-system.md explains each role and records the measured contrast.

// MARK: - Colour

/// A colour with Light, Dark and Increase Contrast variants.
struct Swatch {
    let light: UInt32
    let dark: UInt32
    let lightHigh: UInt32
    let darkHigh: UInt32

    init(_ light: UInt32, _ dark: UInt32, high: UInt32? = nil, darkHigh: UInt32? = nil) {
        self.light = light
        self.dark = dark
        lightHigh = high ?? light
        self.darkHigh = darkHigh ?? dark
    }

    var nsColor: NSColor {
        let s = self
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let hex: UInt32
            switch match {
            case .darkAqua: hex = s.dark
            case .accessibilityHighContrastAqua: hex = s.lightHigh
            case .accessibilityHighContrastDarkAqua: hex = s.darkHigh
            default: hex = s.light
            }
            return NSColor(hex: hex)
        }
    }

    var color: Color { Color(nsColor: nsColor) }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Colour roles. "Plaster and spines": a pale plaster wall, graphite ink, oxblood for what is
/// chosen, deep teal for keyboard focus, ochre for reading marks. Taken from the app icon.
enum Palette {
    // Surfaces
    static let wall = Swatch(0xF3EFE7, 0x18191B).color            // window background
    static let sidebar = Swatch(0xEAE4D8, 0x121315).color         // the index on the left
    static let card = Swatch(0xFCFAF5, 0x222220).color            // catalogue card stock, sheets
    static let field = Swatch(0xFFFFFF, 0x2A2A28).color           // text fields
    static let hover = Swatch(0xE6DFD1, 0x2A2B2D).color           // pointer-over wash on rows
    static let selectedRow = Swatch(0xE9DED9, 0x3A2A27).color     // selected sidebar and list rows
    static let lowerWall = Swatch(0xEDE7DC, 0x151618).color       // below a shelf ledge

    // Ink
    static let ink = Swatch(0x1E2326, 0xEEE8DC, high: 0x000000, darkHigh: 0xFFFFFF).color
    static let ink2 = Swatch(0x4B5055, 0xC2BBAE, high: 0x2E3236, darkHigh: 0xDDD7CC).color
    static let ink3 = Swatch(0x5A5E62, 0xA39D92, high: 0x3E4246, darkHigh: 0xC7C1B6).color

    // Accents
    static let accent = Swatch(0x8E2B25, 0xD9786C, high: 0x6E1F1A, darkHigh: 0xEE958A).color      // oxblood: chosen
    static let accentText = Swatch(0x8E2B25, 0xE58B7F, high: 0x6E1F1A, darkHigh: 0xF3A89E).color
    static let onAccent = Swatch(0xFCFAF5, 0x1B1513, high: 0xFFFFFF, darkHigh: 0x120D0C).color
    static let focus = Swatch(0x2F6B66, 0x7DBDB5, high: 0x1C4743, darkHigh: 0xA6D8D1).color         // teal: keyboard focus
    static let ochreText = Swatch(0x835A12, 0xE1B05A, high: 0x5E400B, darkHigh: 0xEEC67A).color
    static let ochre = Swatch(0xC38B2C, 0xD9A443).color                                             // reading progress marks
    static let tealText = Swatch(0x2A5E59, 0x86C2BA, high: 0x1C4743, darkHigh: 0xA6D8D1).color

    // Lines
    static let control = Swatch(0x7B7468, 0x837D72, high: 0x4E4A43, darkHigh: 0xA8A196).color     // control outlines (3:1)
    static let rule = Swatch(0xD9D1C3, 0x34332F, high: 0x9C9488, darkHigh: 0x5F5B54).color         // decorative hairlines
    static let ledge = Swatch(0x2A2F33, 0xD8D0C2, high: 0x000000, darkHigh: 0xFFFFFF).color         // shelf ledges
    static let cardRule = Swatch(0xC9A9A2, 0x5B3A35).color                                          // the card's red rule
    static let shadow = Swatch(0x2A2116, 0x000000).color

    // States
    static let warningText = Swatch(0x8A4B0C, 0xE7A65C, high: 0x5E3307, darkHigh: 0xF2C08A).color
    static let dangerText = Swatch(0xA0281F, 0xEF8A7E, high: 0x7A1A13, darkHigh: 0xF6AEA5).color
    static let successText = Swatch(0x2D6A3E, 0x8FCB9D, high: 0x1D4A29, darkHigh: 0xB5E0BF).color
}

// MARK: - Type

/// The bundled typefaces: EB Garamond (titles, shelf labels, the catalogue card) and Jost (controls).
/// Both are SIL Open Font License; the licences ship in Resources/Fonts.
enum BundledFonts {
    static func register() {
        guard let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) else { return }
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }
}

/// Interface text size, chosen in View › Text Size (on top of the system's text size setting).
enum TextSize: Int, CaseIterable, Identifiable {
    case small = -1, standard = 0, large = 1, larger = 2
    var id: Int { rawValue }
    var scale: CGFloat {
        switch self {
        case .small: 0.92
        case .standard: 1
        case .large: 1.12
        case .larger: 1.26
        }
    }
    var label: String {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        case .larger: "Larger"
        }
    }
}

private struct TextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

enum TypeFace {
    case garamond(weight: Int = 400, italic: Bool = false)
    case jost(weight: Int = 400)

    func postScriptName() -> String {
        switch self {
        case let .garamond(weight, italic):
            let w = [400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold"][weight] ?? "Regular"
            if italic { return w == "Regular" ? "EBGaramond-Italic" : "EBGaramond-\(w)Italic" }
            return "EBGaramond-\(w)"
        case let .jost(weight):
            let w = [300: "JostRoman-Light", 400: "Jost-Regular", 500: "JostRoman-Medium", 600: "JostRoman-SemiBold", 700: "JostRoman-Bold"][weight]
            return w ?? "Jost-Regular"
        }
    }
}

/// The type scale. Sizes are points at standard text size.
enum TypeStyle {
    case display       // place title, Garamond 30
    case cardTitle     // catalogue card title, Garamond 19
    case cardBody      // catalogue card text, Garamond 15
    case cardSmall     // shelf mark, tracings, Garamond 13.5
    case shelfLabel    // shelf labels, Garamond 15 small caps
    case indexEntry    // author/series/tag index entries, Garamond 16
    case indexLetter   // index letter headings, Garamond 24
    case spine         // spine titles, Garamond 12.5 semibold
    case bookTitle     // titles in lists, Garamond 15.5
    case control       // buttons, Jost 13 medium
    case body          // general text, Jost 13
    case sidebar       // sidebar items, Jost 13.5
    case caption       // secondary details, Jost 11.5
    case micro         // counts, small labels, Jost 10.5 medium
    case section       // sidebar section headings, Jost 11 semibold

    var face: TypeFace {
        switch self {
        case .display, .cardBody, .indexEntry, .indexLetter, .bookTitle: .garamond()
        case .cardTitle: .garamond(weight: 500)
        case .cardSmall, .shelfLabel: .garamond(weight: 500)
        case .spine: .garamond(weight: 600)
        case .control, .micro: .jost(weight: 500)
        case .body, .sidebar, .caption: .jost()
        case .section: .jost(weight: 600)
        }
    }

    var size: CGFloat {
        switch self {
        case .display: 30
        case .cardTitle: 19
        case .cardBody: 15
        case .cardSmall: 13.5
        case .shelfLabel: 15.5
        case .indexEntry: 16
        case .indexLetter: 24
        case .spine: 12.5
        case .bookTitle: 15.5
        case .control: 13
        case .body: 13
        case .sidebar: 13.5
        case .caption: 11.5
        case .micro: 10.5
        case .section: 11
        }
    }

    var relativeTo: Font.TextStyle {
        switch self {
        case .display, .indexLetter: .largeTitle
        case .cardTitle: .title3
        case .caption, .micro, .section: .caption
        default: .body
        }
    }
}

extension Font {
    static func sw(_ style: TypeStyle, scale: CGFloat = 1) -> Font {
        let font = Font.custom(style.face.postScriptName(), size: style.size * scale, relativeTo: style.relativeTo)
        return style == .shelfLabel ? font.smallCaps() : font
    }

    static func garamond(_ size: CGFloat, weight: Int = 400, italic: Bool = false) -> Font {
        .custom(TypeFace.garamond(weight: weight, italic: italic).postScriptName(), size: size)
    }

    static func jost(_ size: CGFloat, weight: Int = 400) -> Font {
        .custom(TypeFace.jost(weight: weight).postScriptName(), size: size)
    }
}

extension NSFont {
    static func sw(_ style: TypeStyle, scale: CGFloat = 1) -> NSFont {
        NSFont(name: style.face.postScriptName(), size: style.size * scale) ?? .systemFont(ofSize: style.size * scale)
    }
}

/// `.swFont(.cardBody)`: the style at the current interface text size.
struct SWFontModifier: ViewModifier {
    @Environment(\.textScale) private var scale
    let style: TypeStyle
    func body(content: Content) -> some View { content.font(.sw(style, scale: scale)) }
}

extension View {
    func swFont(_ style: TypeStyle) -> some View { modifier(SWFontModifier(style: style)) }
}

// MARK: - Space, shape, motion

enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
}

enum Radius {
    static let spine: CGFloat = 2.5
    static let control: CGFloat = 5
    static let field: CGFloat = 5
    static let card: CGFloat = 4
    static let sheet: CGFloat = 8
    static let cover: CGFloat = 2
}

enum Stroke {
    static let hairline: CGFloat = 1
    static let control: CGFloat = 1
    static let focus: CGFloat = 2
    static let ledge: CGFloat = 3
}

enum Metrics {
    static let sidebarWidth: CGFloat = 228
    static let cardWidth: CGFloat = 336
    static let headerHeight: CGFloat = 76
    static let minWindow = CGSize(width: 900, height: 560)
}

/// Motion: short, quiet, and off when Reduce Motion is on.
enum Motion {
    static let quick = Animation.easeOut(duration: 0.14)
    static let lift = Animation.spring(response: 0.26, dampingFraction: 0.82)
    static let panel = Animation.easeInOut(duration: 0.2)

    static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}

// MARK: - Spine colours

enum SpineInk {
    /// The cover's colour, kept in a range where text on it stays readable and the shelf stays calm.
    static func spineColor(_ rgb: Int?, dark: Bool) -> NSColor {
        guard let rgb else { return dark ? NSColor(hex: 0x3A3C40) : NSColor(hex: 0x8C857A) }
        var r = CGFloat((rgb >> 16) & 0xFF) / 255, g = CGFloat((rgb >> 8) & 0xFF) / 255, b = CGFloat(rgb & 0xFF) / 255
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 1
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        s = min(s, 0.62)
        v = dark ? min(max(v, 0.30), 0.78) : min(max(v, 0.22), 0.86)
        var c = NSColor(hue: h, saturation: s, brightness: v, alpha: 1)
        // Nudge the brightness away from the title colour until the title reaches 4.5:1.
        let text = textColor(on: c)
        let lighten = luminance(text) < 0.2
        var steps = 0
        while contrast(text, c) < 4.6 && steps < 30 {
            v = lighten ? min(1, v + 0.025) : max(0, v - 0.025)
            if lighten { s = max(0, s - 0.01) }
            c = NSColor(hue: h, saturation: s, brightness: v, alpha: 1)
            steps += 1
        }
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    /// Cream or graphite text, whichever has more contrast on the spine (at least 4.5:1 in practice).
    static func textColor(on background: NSColor) -> NSColor {
        let light = NSColor(hex: 0xFCFAF5), dark = NSColor(hex: 0x1E2326)
        return contrast(light, background) >= contrast(dark, background) ? light : dark
    }

    static func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        func f(_ x: CGFloat) -> CGFloat { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(s.redComponent) + 0.7152 * f(s.greenComponent) + 0.0722 * f(s.blueComponent)
    }

    static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
