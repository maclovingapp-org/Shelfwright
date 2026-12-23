import SwiftUI

/// Shelfwright's own icons, drawn on a 16-point grid with one stroke weight (1.4 pt at 16 pt) and
/// round ends. No SF Symbols in the app's own windows.
enum Glyph: String, CaseIterable {
    case add, minus, search, shelf, covers, list, author, series, tag, collection, savedSearch, duplicates,
         missingCover, missingDetails, device, eject, read, edit, lookup, convert, send, trash, star, starFilled,
         chevronRight, chevronLeft, chevronDown, close, bookmark, bookmarkFilled, highlight, contents, textSettings,
         sidebar, card, clock, check, warning, lock, folder, more, sort, note, home, index

    /// Strokes (and fills) in 16 × 16 coordinates.
    fileprivate func draw(_ p: inout Path) {
        func line(_ a: CGPoint, _ b: CGPoint) { p.move(to: a); p.addLine(to: b) }
        func poly(_ pts: [CGPoint], close: Bool = true) {
            guard let first = pts.first else { return }
            p.move(to: first)
            for pt in pts.dropFirst() { p.addLine(to: pt) }
            if close { p.closeSubpath() }
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat = 1.2) {
            p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: r, height: r))
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        typealias P = CGPoint
        switch self {
        case .add:
            line(P(x: 8, y: 3), P(x: 8, y: 13)); line(P(x: 3, y: 8), P(x: 13, y: 8))
        case .minus:
            line(P(x: 3, y: 8), P(x: 13, y: 8))
        case .search:
            circle(7, 7, 4.3); line(P(x: 10.2, y: 10.2), P(x: 13.6, y: 13.6))
        case .shelf:
            rect(2.5, 4.5, 2.8, 8.5, r: 0.8); rect(6.4, 2.5, 2.6, 10.5, r: 0.8)
            p.move(to: P(x: 10.3, y: 13)); p.addLine(to: P(x: 12.2, y: 5)); p.addLine(to: P(x: 14.2, y: 5.5)); p.addLine(to: P(x: 12.6, y: 13))
            line(P(x: 1.5, y: 13.5), P(x: 14.5, y: 13.5))
        case .covers:
            rect(2.5, 2.5, 4.5, 6, r: 0.8); rect(9, 2.5, 4.5, 6, r: 0.8)
            line(P(x: 1.5, y: 10.5), P(x: 14.5, y: 10.5)); line(P(x: 1.5, y: 13.5), P(x: 14.5, y: 13.5))
        case .list:
            for y in [4.0, 8.0, 12.0] { line(P(x: 5.5, y: y), P(x: 13.5, y: y)); line(P(x: 2.5, y: y), P(x: 2.8, y: y)) }
        case .author:
            circle(8, 5.3, 2.6)
            p.move(to: P(x: 3, y: 13.5)); p.addCurve(to: P(x: 13, y: 13.5), control1: P(x: 3.6, y: 8.7), control2: P(x: 12.4, y: 8.7))
        case .series:
            rect(2.5, 10.5, 11, 3, r: 0.8); rect(3.5, 6.5, 10, 3, r: 0.8); rect(2.5, 2.5, 11, 3, r: 0.8)
        case .tag:
            poly([P(x: 2.5, y: 2.5), P(x: 8.3, y: 2.5), P(x: 13.8, y: 8), P(x: 8, y: 13.8), P(x: 2.5, y: 8.3)])
            circle(5.6, 5.6, 0.9)
        case .collection:
            rect(2.5, 4.5, 11, 9, r: 1.2); line(P(x: 3.5, y: 2.5), P(x: 12.5, y: 2.5))
            line(P(x: 6.5, y: 8.5), P(x: 9.5, y: 8.5))
        case .savedSearch:
            poly([P(x: 2.5, y: 3), P(x: 13.5, y: 3), P(x: 9.4, y: 8.4), P(x: 9.4, y: 13.2), P(x: 6.6, y: 11.8), P(x: 6.6, y: 8.4)])
        case .duplicates:
            rect(2.5, 5, 7.5, 9, r: 1); p.move(to: P(x: 6, y: 5)); p.addLine(to: P(x: 6, y: 2.5)); p.addLine(to: P(x: 13.5, y: 2.5))
            p.addLine(to: P(x: 13.5, y: 11.5)); p.addLine(to: P(x: 10, y: 11.5))
        case .missingCover:
            rect(3.5, 2, 9, 12, r: 1); line(P(x: 5.5, y: 5.5), P(x: 10.5, y: 10.5)); line(P(x: 10.5, y: 5.5), P(x: 5.5, y: 10.5))
        case .missingDetails:
            rect(2.5, 3.5, 11, 9, r: 1); line(P(x: 4.8, y: 6.5), P(x: 11.2, y: 6.5)); line(P(x: 4.8, y: 9.5), P(x: 8, y: 9.5))
            circle(10.5, 9.5, 0.1)
        case .device:
            rect(4, 1.5, 8, 13, r: 1.5); line(P(x: 6.5, y: 12), P(x: 9.5, y: 12))
        case .eject:
            poly([P(x: 3, y: 9.3), P(x: 8, y: 3.5), P(x: 13, y: 9.3)]); line(P(x: 3, y: 12.5), P(x: 13, y: 12.5))
        case .read:
            p.move(to: P(x: 8, y: 4.5)); p.addCurve(to: P(x: 1.5, y: 3.8), control1: P(x: 6.2, y: 3.2), control2: P(x: 3.5, y: 3.1))
            p.addLine(to: P(x: 1.5, y: 12.6)); p.addCurve(to: P(x: 8, y: 13.5), control1: P(x: 3.5, y: 12), control2: P(x: 6.2, y: 12.2))
            p.addCurve(to: P(x: 14.5, y: 12.6), control1: P(x: 9.8, y: 12.2), control2: P(x: 12.5, y: 12))
            p.addLine(to: P(x: 14.5, y: 3.8)); p.addCurve(to: P(x: 8, y: 4.5), control1: P(x: 12.5, y: 3.1), control2: P(x: 9.8, y: 3.2))
            line(P(x: 8, y: 4.5), P(x: 8, y: 13.5))
        case .edit:
            poly([P(x: 2.8, y: 13.2), P(x: 3.4, y: 10.4), P(x: 10.9, y: 2.9), P(x: 13.1, y: 5.1), P(x: 5.6, y: 12.6)])
            line(P(x: 9.4, y: 4.4), P(x: 11.6, y: 6.6))
        case .lookup:
            circle(8, 8, 5.6); p.addEllipse(in: CGRect(x: 5.4, y: 2.4, width: 5.2, height: 11.2)); line(P(x: 2.4, y: 8), P(x: 13.6, y: 8))
        case .convert:
            line(P(x: 2.5, y: 5.5), P(x: 12.5, y: 5.5)); poly([P(x: 10, y: 3), P(x: 12.5, y: 5.5), P(x: 10, y: 8)], close: false)
            line(P(x: 13.5, y: 10.5), P(x: 3.5, y: 10.5)); poly([P(x: 6, y: 8), P(x: 3.5, y: 10.5), P(x: 6, y: 13)], close: false)
        case .send:
            poly([P(x: 2.5, y: 9), P(x: 2.5, y: 13.5), P(x: 13.5, y: 13.5), P(x: 13.5, y: 9)], close: false)
            line(P(x: 8, y: 2), P(x: 8, y: 10)); poly([P(x: 5, y: 7), P(x: 8, y: 10), P(x: 11, y: 7)], close: false)
        case .trash:
            line(P(x: 2.5, y: 4.5), P(x: 13.5, y: 4.5)); poly([P(x: 6, y: 4.5), P(x: 6, y: 2.5), P(x: 10, y: 2.5), P(x: 10, y: 4.5)], close: false)
            poly([P(x: 4, y: 4.5), P(x: 4.8, y: 13.8), P(x: 11.2, y: 13.8), P(x: 12, y: 4.5)], close: false)
        case .star, .starFilled:
            var pts: [P] = []
            for i in 0..<10 {
                let angle = Double(i) * .pi / 5 - .pi / 2
                let r = i % 2 == 0 ? 6.2 : 2.6
                pts.append(P(x: 8 + r * cos(angle), y: 8.6 + r * sin(angle)))
            }
            poly(pts)
        case .chevronRight:
            poly([P(x: 6, y: 3.5), P(x: 10.5, y: 8), P(x: 6, y: 12.5)], close: false)
        case .chevronLeft:
            poly([P(x: 10, y: 3.5), P(x: 5.5, y: 8), P(x: 10, y: 12.5)], close: false)
        case .chevronDown:
            poly([P(x: 3.5, y: 6), P(x: 8, y: 10.5), P(x: 12.5, y: 6)], close: false)
        case .close:
            line(P(x: 4, y: 4), P(x: 12, y: 12)); line(P(x: 12, y: 4), P(x: 4, y: 12))
        case .bookmark, .bookmarkFilled:
            poly([P(x: 4.5, y: 2), P(x: 11.5, y: 2), P(x: 11.5, y: 14), P(x: 8, y: 11), P(x: 4.5, y: 14)])
        case .highlight:
            poly([P(x: 9.5, y: 2.5), P(x: 13.5, y: 6.5), P(x: 8, y: 12), P(x: 4, y: 8)])
            poly([P(x: 4, y: 8), P(x: 2.5, y: 11.5), P(x: 4.5, y: 13.5), P(x: 8, y: 12)], close: false)
        case .contents:
            line(P(x: 2.5, y: 4), P(x: 13.5, y: 4)); line(P(x: 5.5, y: 8), P(x: 13.5, y: 8)); line(P(x: 5.5, y: 12), P(x: 13.5, y: 12))
        case .textSettings:
            poly([P(x: 1.8, y: 13), P(x: 5.8, y: 3), P(x: 9.8, y: 13)], close: false); line(P(x: 3.3, y: 9.6), P(x: 8.3, y: 9.6))
            poly([P(x: 10, y: 13), P(x: 12.2, y: 7.5), P(x: 14.4, y: 13)], close: false); line(P(x: 10.9, y: 11.2), P(x: 13.5, y: 11.2))
        case .sidebar:
            rect(1.8, 2.8, 12.4, 10.4, r: 1.5); line(P(x: 6, y: 2.8), P(x: 6, y: 13.2))
        case .card:
            rect(1.8, 3.2, 12.4, 9.6, r: 1); line(P(x: 4, y: 6.2), P(x: 12, y: 6.2)); line(P(x: 4, y: 8.8), P(x: 9.5, y: 8.8))
        case .clock:
            circle(8, 8, 5.8); poly([P(x: 8, y: 4.5), P(x: 8, y: 8), P(x: 10.5, y: 9.5)], close: false)
        case .check:
            poly([P(x: 3, y: 8.5), P(x: 6.5, y: 12), P(x: 13, y: 4.5)], close: false)
        case .warning:
            poly([P(x: 8, y: 2.2), P(x: 14.2, y: 13.3), P(x: 1.8, y: 13.3)]); line(P(x: 8, y: 6.3), P(x: 8, y: 9.5)); line(P(x: 8, y: 11.4), P(x: 8, y: 11.5))
        case .lock:
            rect(3.5, 7, 9, 7, r: 1.2); p.move(to: P(x: 5.5, y: 7)); p.addLine(to: P(x: 5.5, y: 5))
            p.addArc(center: P(x: 8, y: 5), radius: 2.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: P(x: 10.5, y: 7))
        case .folder:
            poly([P(x: 2, y: 3.5), P(x: 6.2, y: 3.5), P(x: 7.7, y: 5.2), P(x: 14, y: 5.2), P(x: 14, y: 13), P(x: 2, y: 13)])
        case .more:
            circle(3.5, 8, 0.4); circle(8, 8, 0.4); circle(12.5, 8, 0.4)
        case .sort:
            line(P(x: 5, y: 2.5), P(x: 5, y: 13)); poly([P(x: 2.5, y: 5), P(x: 5, y: 2.5), P(x: 7.5, y: 5)], close: false)
            line(P(x: 11, y: 3), P(x: 11, y: 13.5)); poly([P(x: 8.5, y: 11), P(x: 11, y: 13.5), P(x: 13.5, y: 11)], close: false)
        case .note:
            poly([P(x: 2.5, y: 3), P(x: 13.5, y: 3), P(x: 13.5, y: 11), P(x: 7, y: 11), P(x: 4, y: 13.8), P(x: 4, y: 11), P(x: 2.5, y: 11)])
        case .home:
            poly([P(x: 2.5, y: 7.5), P(x: 8, y: 2.5), P(x: 13.5, y: 7.5)], close: false); poly([P(x: 4, y: 6.5), P(x: 4, y: 13.5), P(x: 12, y: 13.5), P(x: 12, y: 6.5)], close: false)
        case .index:
            line(P(x: 2.5, y: 3.5), P(x: 5.5, y: 3.5)); line(P(x: 7.5, y: 3.5), P(x: 13.5, y: 3.5))
            line(P(x: 2.5, y: 8), P(x: 5.5, y: 8)); line(P(x: 7.5, y: 8), P(x: 13.5, y: 8))
            line(P(x: 2.5, y: 12.5), P(x: 5.5, y: 12.5)); line(P(x: 7.5, y: 12.5), P(x: 11, y: 12.5))
        }
    }

    var isFilled: Bool { self == .starFilled || self == .bookmarkFilled || self == .more }
}

struct GlyphShape: Shape {
    let glyph: Glyph

    func path(in rect: CGRect) -> Path {
        var p = Path()
        glyph.draw(&p)
        let scale = min(rect.width, rect.height) / 16
        return p.applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: rect.minX / scale, y: rect.minY / scale))
    }
}

/// A glyph at `size` points in `color` (the current foreground style by default).
struct GlyphView: View {
    let glyph: Glyph
    var size: CGFloat = 16
    var color: Color? = nil

    init(_ glyph: Glyph, size: CGFloat = 16, color: Color? = nil) {
        self.glyph = glyph
        self.size = size
        self.color = color
    }

    var body: some View {
        let lineWidth = max(1.1, 1.4 * size / 16)
        let shape = GlyphShape(glyph: glyph)
        ZStack {
            if glyph.isFilled {
                shape.fill(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
            }
            shape.stroke(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground),
                         style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
