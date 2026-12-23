import ShelfwrightCore
import SwiftUI

/// One book's place on a shelf.
struct ShelfItem: Identifiable, Equatable {
    enum Kind: Equatable { case spine, face }
    let book: Book
    let kind: Kind
    let width: CGFloat
    let height: CGFloat
    var id: BookID { book.id }
    static func == (a: ShelfItem, b: ShelfItem) -> Bool { a.book == b.book && a.kind == b.kind && a.width == b.width && a.height == b.height }
}

/// A run of books from one group on a shelf, with its label on the shelf edge below.
struct ShelfSegment: Identifiable, Equatable {
    let id: String
    let label: String
    let labelPlace: Place?
    let count: Int
    let continued: Bool
    let items: [ShelfItem]
    let width: CGFloat
}

/// One shelf: groups side by side, each labelled on the ledge.
struct ShelfRow: Identifiable, Equatable {
    let id: String
    let segments: [ShelfSegment]
    var items: [ShelfItem] { segments.flatMap(\.items) }
}

/// Packs groups of books along shelves of a given width, the way a bookcase is filled: one group
/// after another, a gap between them, wrapping onto the next shelf. Pure and fast (10,000 books in a
/// few ms), and every row has a fixed height, so the lazy stack never has to measure.
enum ShelfLayout {
    static let tallest: CGFloat = 196
    static let faceHeight: CGFloat = 186
    static let gap: CGFloat = 3
    static let groupGap: CGFloat = 30
    static let labelHeight: CGFloat = 28
    static let rowHeight: CGFloat = tallest + 16 + Stroke.ledge + labelHeight + 14

    static func spineSize(_ book: Book) -> CGSize {
        // Height varies with the title so a shelf looks like real books; width with the book's length.
        var hash: UInt64 = 1469598103934665603
        for b in book.metadata.title.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        let height = 150 + CGFloat(hash % 47)
        let width: CGFloat
        if let pages = book.metadata.pageCount, pages > 0 {
            width = min(46, max(18, 14 + sqrt(CGFloat(pages)) * 1.4))
        } else {
            let kb = CGFloat(max(1, book.files.first(where: { $0.format != .pdf && $0.format != .cbz })?.size ?? book.totalSize / 4)) / 1024
            width = min(46, max(18, 16 + sqrt(kb) * 0.9))
        }
        return CGSize(width: width.rounded(), height: height)
    }

    /// Width the label needs (small caps, tracked) plus its count.
    static func labelWidth(_ label: String, count: Int) -> CGFloat {
        let font = NSFont(name: TypeFace.garamond(weight: 500).postScriptName(), size: TypeStyle.shelfLabel.size * 0.8) ?? .systemFont(ofSize: 12)
        let text = NSAttributedString(string: label.uppercased(), attributes: [.font: font])
        return ceil(text.size().width + CGFloat(label.count) * 0.6 + CGFloat(String(count).count) * 8 + 14)
    }

    static func rows(_ groups: [ShelfGroup], width: CGFloat, style: ShelfStyle) -> [ShelfRow] {
        let available = max(200, width)
        let spacing = style == .covers ? 18 : gap
        var rows: [ShelfRow] = []
        var segments: [ShelfSegment] = []
        var used: CGFloat = 0
        func flushRow() {
            guard !segments.isEmpty else { return }
            rows.append(ShelfRow(id: segments[0].id, segments: segments))
            segments = []
            used = 0
        }
        for group in groups {
            let labelWidth = labelWidth(group.label, count: group.books.count)
            var current: [ShelfItem] = []
            var currentWidth: CGFloat = 0
            var part = 0
            func flushSegment() {
                guard !current.isEmpty else { return }
                let w = part == 0 ? max(currentWidth, labelWidth) : currentWidth
                segments.append(ShelfSegment(id: "\(group.id)#\(part)", label: group.label, labelPlace: group.place, count: group.books.count,
                                             continued: part > 0, items: current, width: w))
                used += (segments.count > 1 ? groupGap : 0) + w
                part += 1
                current = []
                currentWidth = 0
            }
            for (i, book) in group.books.enumerated() {
                let item: ShelfItem
                if style == .covers || (i == 0 && group.books.count >= 3) {
                    item = ShelfItem(book: book, kind: .face, width: (faceHeight * 0.66).rounded(), height: faceHeight)
                } else {
                    let size = spineSize(book)
                    item = ShelfItem(book: book, kind: .spine, width: size.width, height: size.height)
                }
                let lead = segments.isEmpty ? 0 : groupGap
                let extra = (current.isEmpty ? 0 : spacing) + item.width
                let needed = max(currentWidth + extra, current.isEmpty && part == 0 ? labelWidth : 0)
                if used + lead + needed > available {
                    if !current.isEmpty { flushSegment() }
                    flushRow()
                }
                currentWidth += (current.isEmpty ? 0 : spacing) + item.width
                current.append(item)
            }
            flushSegment()
        }
        flushRow()
        return rows
    }
}

struct ShelfView: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [ShelfRow] = []
    @State private var width: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            ShelfRowView(row: row, style: model.shelfStyle)
                                .id(row.id)
                        }
                    }
                    .padding(.horizontal, Space.xl)
                    .padding(.top, Space.m)
                    .padding(.bottom, Space.xxl)
                }
                .scrollContentBackground(.hidden)
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .delete, .deleteForward]) { press in
                    handle(press, proxy: proxy)
                }
                .onChange(of: model.focusedBook) { _, id in
                    guard let id, let row = rows.first(where: { $0.items.contains { $0.id == id } }) else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(row.id) }
                }
            }
            .onAppear { relayout(width: geo.size.width) }
            .onChange(of: geo.size.width) { _, w in relayout(width: w) }
        }
        .onChange(of: model.groups.map(\.id)) { relayout(width: width) }
        .onChange(of: model.visible) { relayout(width: width) }
        .onChange(of: model.shelfStyle) { relayout(width: width) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelves")
    }

    private func relayout(width: CGFloat) {
        self.width = width
        rows = ShelfLayout.rows(model.groups, width: width - Space.xl * 2, style: model.shelfStyle)
    }

    private func handle(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        let order = rows.flatMap { $0.items.map(\.id) }
        guard !order.isEmpty else { return .ignored }
        let current = model.focusedBook.flatMap { order.firstIndex(of: $0) }
        func move(to index: Int) {
            let id = order[max(0, min(order.count - 1, index))]
            if press.modifiers.contains(.shift) { model.selection.insert(id) } else { model.selection = [id] }
            model.focusedBook = id
        }
        switch press.key {
        case .rightArrow: move(to: (current ?? -1) + 1)
        case .leftArrow: move(to: (current ?? 1) - 1)
        case .downArrow, .upArrow:
            guard let current, let rowIndex = rows.firstIndex(where: { $0.items.contains { $0.id == order[current] } }) else { move(to: 0); break }
            let target = press.key == .downArrow ? rowIndex + 1 : rowIndex - 1
            guard rows.indices.contains(target) else { break }
            let column = rows[rowIndex].items.firstIndex { $0.id == order[current] } ?? 0
            let items = rows[target].items
            let id = items[min(column, items.count - 1)].id
            if press.modifiers.contains(.shift) { model.selection.insert(id) } else { model.selection = [id] }
            model.focusedBook = id
        case .return, .space:
            if let id = model.focusedBook ?? model.selection.first { ReaderOpener.open(id, model: model) }
        case .delete, .deleteForward:
            BookActions.confirmRemove(Array(model.selection), model: model)
        default: return .ignored
        }
        return .handled
    }
}

struct ShelfRowView: View {
    let row: ShelfRow
    let style: ShelfStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: ShelfLayout.groupGap) {
                ForEach(row.segments) { segment in
                    HStack(alignment: .bottom, spacing: style == .covers ? 18 : ShelfLayout.gap) {
                        ForEach(segment.items) { item in ShelfBook(item: item) }
                    }
                    .frame(width: segment.width, alignment: .bottomLeading)
                }
            }
            .frame(height: ShelfLayout.tallest + 16, alignment: .bottomLeading)
            Rectangle()
                .fill(Palette.ledge)
                .frame(height: Stroke.ledge)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: ShelfLayout.groupGap) {
                ForEach(row.segments) { segment in
                    Group {
                        if segment.continued {
                            Color.clear
                        } else {
                            ShelfLabel(text: segment.label, count: segment.count, place: segment.labelPlace)
                        }
                    }
                    .frame(width: segment.width, alignment: .leading)
                }
            }
            .frame(height: ShelfLayout.labelHeight, alignment: .topLeading)
            Spacer().frame(height: 14)
        }
    }
}

/// "Austen, Jane · 6", set in small caps; clicking it opens that author or series.
struct ShelfLabel: View {
    @Environment(AppModel.self) private var model
    let text: String
    let count: Int
    let place: Place?
    var continued = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs + 2) {
            Text(text)
                .swFont(.shelfLabel)
                .tracking(0.6)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(hovering && place != nil ? Palette.accentText : (continued ? Palette.ink3 : Palette.ink))
                .underline(hovering && place != nil, color: Palette.accentText)
            if !continued {
                Text(count.formatted())
                    .font(.garamond(13.5))
                    .foregroundStyle(Palette.ink3)
            }
        }
        .padding(.top, Space.xs + 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if let place { model.place = place } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(place == nil ? .isHeader : [.isHeader, .isButton])
        .accessibilityLabel("\(text), \(count) \(count == 1 ? "book" : "books")")
    }
}

/// A book on the shelf: its spine, or its cover facing out.
struct ShelfBook: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ShelfItem
    @State private var hovering = false

    var body: some View {
        let selected = model.selection.contains(item.id)
        let focused = model.focusedBook == item.id
        let lift: CGFloat = selected ? 10 : (hovering ? 4 : 0)
        ZStack(alignment: .bottom) {
            Group {
                switch item.kind {
                case .spine: SpineView(book: item.book, size: CGSize(width: item.width, height: item.height))
                case .face: CoverView(book: item.book, height: item.height)
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.book.isProtected {
                    GlyphView(.lock, size: 11, color: Palette.onAccent)
                        .padding(3)
                        .background(Circle().fill(Palette.accent))
                        .padding(4)
                }
            }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: Radius.spine + 2).strokeBorder(Palette.focus, lineWidth: Stroke.focus).padding(-3)
                }
            }
            .offset(y: -lift)
            // The selected book's mark on the ledge.
            if selected {
                Rectangle().fill(Palette.accent).frame(width: max(8, item.width - 6), height: 3).offset(y: Stroke.ledge + 3)
            }
            if let progress = item.book.progress, progress > 0.01, item.kind == .face {
                ProgressLine(value: progress, color: Palette.ochre).frame(width: item.width - 10).offset(y: -lift - 5)
            }
        }
        .frame(width: item.width, height: ShelfLayout.tallest + 16, alignment: .bottom)
        .animation(Motion.animation(Motion.lift, reduceMotion: reduceMotion), value: lift)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(TapGesture(count: 2).onEnded { ReaderOpener.open(item.id, model: model) })
        .simultaneousGesture(TapGesture().modifiers(.command).onEnded { toggle() })
        .simultaneousGesture(TapGesture().modifiers(.shift).onEnded { extend() })
        .simultaneousGesture(TapGesture().onEnded {
            if !NSEvent.modifierFlags.contains(.command) && !NSEvent.modifierFlags.contains(.shift) {
                model.selection = [item.id]
                model.focusedBook = item.id
            }
        })
        .draggable(BookDrag.string(model.selection.contains(item.id) ? Array(model.selection) : [item.id])) {
            CoverView(book: item.book, height: 90)
        }
        .contextMenu { BookContextMenu(ids: model.selection.contains(item.id) ? Array(model.selection) : [item.id]) }
        .help("\(item.book.title)\n\(item.book.authorLine)")
        .accessibilityElement()
        .accessibilityLabel("\(item.book.title), by \(item.book.authorLine)")
        .accessibilityValue([selected ? "Selected" : nil, item.book.isProtected ? "Protected" : nil,
                             item.book.progress.map { "\(Int($0 * 100)) percent read" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.selection = [item.id]; model.focusedBook = item.id }
        .accessibilityAction(named: "Read") { ReaderOpener.open(item.id, model: model) }
    }

    private func toggle() {
        if model.selection.contains(item.id) { model.selection.remove(item.id) } else { model.selection.insert(item.id) }
        model.focusedBook = item.id
    }

    private func extend() {
        let order = model.visible.map(\.id)
        guard let anchor = model.focusedBook, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: item.id) else {
            model.selection = [item.id]
            return
        }
        model.selection.formUnion(order[min(a, b)...max(a, b)])
    }
}

/// A spine in the cover's colour, the title set along it, two thin bands at the head and foot.
struct SpineView: View {
    let book: Book
    let size: CGSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let background = SpineInk.spineColor(book.spineColor, dark: scheme == .dark)
        let ink = Color(nsColor: SpineInk.textColor(on: background))
        ZStack {
            RoundedRectangle(cornerRadius: Radius.spine).fill(Color(nsColor: background))
            VStack(spacing: 0) {
                bands(ink).padding(.top, 10)
                Spacer(minLength: 0)
                bands(ink).padding(.bottom, 12)
            }
            .padding(.horizontal, 4)
            Text(book.title)
                .font(.garamond(min(12.5, size.width * 0.42), weight: 600))
                .foregroundStyle(ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: size.height - 44)
                .rotationEffect(.degrees(90))
                .frame(width: size.width, height: size.height - 44)
        }
        .frame(width: size.width, height: size.height)
    }

    private func bands(_ ink: Color) -> some View {
        VStack(spacing: 2.5) {
            Rectangle().fill(ink.opacity(0.5)).frame(height: 1)
            Rectangle().fill(ink.opacity(0.5)).frame(height: 1)
        }
    }
}
