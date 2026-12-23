import PDFKit
import ShelfwrightCore
import SwiftUI

/// A reader window for one book. EPUB (and MOBI/AZW3 through a cached conversion) in the EPUB
/// reader; PDF and comics in simple viewers.
struct ReaderWindowRoot: View {
    @Environment(AppModel.self) private var app
    let bookID: BookID?

    var body: some View {
        Group {
            if let bookID, let book = app.books[bookID] {
                switch book.primaryFile?.format {
                case .pdf where book.file(.epub) == nil: PDFReader(book: book)
                case .cbz where book.file(.epub) == nil: ComicReader(book: book)
                default: EPUBReaderScreen(book: book, app: app)
                }
            } else if !app.isLoaded {
                Color.clear
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("This book is no longer in the library.").swFont(.cardBody).foregroundStyle(Palette.ink)
                }
                .padding(Space.xxl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Palette.wall)
            }
        }
        .frame(minWidth: 520, minHeight: 480)
        .environment(\.textScale, app.textSize.scale)
    }
}

struct EPUBReaderScreen: View {
    @State private var model: EPUBReaderModel
    @Environment(\.colorScheme) private var scheme
    @State private var showSettings = false

    init(book: Book, app: AppModel) {
        _model = State(initialValue: EPUBReaderModel(book: book, app: app))
    }

    var body: some View {
        let theme = model.settings.effectiveTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            if model.sidebar != nil {
                ReaderSidebar(model: model)
                    .frame(width: 280)
                Rule(vertical: true)
            }
            VStack(spacing: 0) {
                topStrip(theme)
                ZStack {
                    theme.chrome
                    if let error = model.loadError {
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text("This book can't be opened").swFont(.cardTitle)
                            Text(error).swFont(.cardBody)
                        }
                        .foregroundStyle(theme.ink)
                        .padding(Space.xxl)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        EPUBPageView(model: model)
                            .accessibilityLabel("Book page")
                    }
                }
                bottomStrip(theme)
            }
        }
        .background(theme.chrome)
        .focusedSceneValue(\.reader, model)
        .navigationTitle(model.title)
        .task {
            model.isDark = scheme == .dark
            EPUBReaderModel.current = model
            await model.open()
        }
        .onChange(of: scheme) { _, s in
            model.isDark = s == .dark
            model.applySettings()
        }
        .onDisappear { Task { await model.saveNow() } }
    }

    private func topStrip(_ theme: ReaderTheme) -> some View {
        HStack(spacing: Space.xs) {
            Spacer().frame(width: model.sidebar == nil ? 70 : 0)
            IconButton(glyph: .contents, label: "Contents and notes", isOn: model.sidebar != nil) {
                model.sidebar = model.sidebar == nil ? .contents : nil
            }
            Spacer()
            Text(model.title)
                .swFont(.cardBody)
                .foregroundStyle(theme.ink.opacity(0.85))
                .lineLimit(1)
            Spacer()
            if model.selection != nil {
                Button { model.highlightSelection() } label: { GlyphLabel(glyph: .highlight, title: "Highlight") }
                    .buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
                    .keyboardShortcut("h", modifiers: [.command, .control])
                Button { model.addNoteToSelection() } label: { GlyphLabel(glyph: .note, title: "Note") }
                    .buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
            }
            IconButton(glyph: model.isBookmarked ? .bookmarkFilled : .bookmark, label: model.isBookmarked ? "Remove Bookmark" : "Add Bookmark", isOn: model.isBookmarked) {
                model.toggleBookmark()
            }
            IconButton(glyph: .search, label: "Search in Book", isOn: model.sidebar == .search) {
                model.sidebar = model.sidebar == .search ? nil : .search
            }
            IconButton(glyph: .textSettings, label: "Text and Layout", isOn: showSettings) { showSettings.toggle() }
                .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                    ReaderSettingsPanel(model: model)
                }
        }
        .padding(.horizontal, Space.s)
        .frame(height: 40)
        .background(theme.chrome)
        .gesture(WindowDragGesture())
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    private func bottomStrip(_ theme: ReaderTheme) -> some View {
        HStack(spacing: Space.m) {
            Text(model.chapterTitle)
                .swFont(.caption)
                .foregroundStyle(theme.ink.opacity(0.75))
                .lineLimit(1)
                .frame(maxWidth: 260, alignment: .leading)
            ProgressLine(value: model.progress, color: Palette.ochre)
                .frame(maxWidth: .infinity)
            Text(model.settings.layout == .paged ? "Page \(model.page + 1) of \(model.pages) · \(Int(model.progress * 100))%" : "\(Int(model.progress * 100))%")
                .swFont(.caption)
                .monospacedDigit()
                .foregroundStyle(theme.ink.opacity(0.75))
        }
        .padding(.horizontal, Space.l)
        .frame(height: 30)
        .background(theme.chrome)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Chapter \(model.chapterTitle), \(Int(model.progress * 100)) percent through the book")
    }
}

struct ReaderSettingsPanel: View {
    @Bindable var model: EPUBReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Theme").swFont(.micro).foregroundStyle(Palette.ink2)
            HStack(spacing: Space.s) {
                ForEach(ReaderTheme.allCases) { t in
                    Button { model.settings.theme = t; model.settings.followsAppearance = false } label: {
                        Text("Aa").font(.garamond(16, weight: 500)).foregroundStyle(t.ink)
                            .frame(width: 44, height: 34)
                            .background(RoundedRectangle(cornerRadius: Radius.control).fill(t.chrome))
                            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(model.settings.theme == t ? Palette.accent : Palette.control, lineWidth: model.settings.theme == t ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.title)
                    .accessibilityAddTraits(model.settings.theme == t ? .isSelected : [])
                }
            }
            Toggle("Match light and dark appearance", isOn: $model.settings.followsAppearance).toggleStyle(SWCheckboxStyle()).swFont(.caption)
            Rule()
            Text("Typeface").swFont(.micro).foregroundStyle(Palette.ink2)
            Picker("Typeface", selection: $model.settings.font) {
                ForEach(ReaderFont.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 220)
            stepper("Size", value: "\(model.settings.fontSize)%", minus: { model.settings.fontSize = max(70, model.settings.fontSize - 10) },
                    plus: { model.settings.fontSize = min(220, model.settings.fontSize + 10) })
            stepper("Line spacing", value: String(format: "%.2g", model.settings.lineSpacing), minus: { model.settings.lineSpacing = max(1.1, model.settings.lineSpacing - 0.15) },
                    plus: { model.settings.lineSpacing = min(2.2, model.settings.lineSpacing + 0.15) })
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Margins").swFont(.micro).foregroundStyle(Palette.ink2)
                SWSegmented(options: [(0, "Narrow", nil), (1, "Normal", nil), (2, "Wide", nil)], selection: $model.settings.margin, label: "Margins")
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Layout").swFont(.micro).foregroundStyle(Palette.ink2)
                SWSegmented(options: [(ReaderSettings.LayoutMode.paged, "Pages", nil), (ReaderSettings.LayoutMode.scroll, "Scroll", nil)], selection: $model.settings.layout, label: "Layout")
            }
        }
        .padding(Space.l)
        .frame(width: 260)
        .background(Palette.card)
    }

    private func stepper(_ title: String, value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack {
            Text(title).swFont(.control).foregroundStyle(Palette.ink)
            Spacer()
            Button(action: minus) { GlyphView(.minus, size: 12) }.buttonStyle(SWIconButtonStyle(size: 24)).accessibilityLabel("Decrease \(title)")
            Text(value).swFont(.caption).monospacedDigit().foregroundStyle(Palette.ink2).frame(width: 44)
            Button(action: plus) { GlyphView(.add, size: 12) }.buttonStyle(SWIconButtonStyle(size: 24)).accessibilityLabel("Increase \(title)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

struct ReaderSidebar: View {
    @Bindable var model: EPUBReaderModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SWSegmented(options: [(EPUBReaderModel.SidebarTab.contents, "Contents", nil), (.bookmarks, "Marks", nil), (.highlights, "Notes", nil), (.search, "Search", nil)],
                        selection: Binding(get: { model.sidebar ?? .contents }, set: { model.sidebar = $0 }), label: "Sidebar")
                .padding(.horizontal, Space.m)
                .padding(.top, 44)
                .padding(.bottom, Space.s)
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch model.sidebar ?? .contents {
                    case .contents: contents
                    case .bookmarks: bookmarks
                    case .highlights: highlights
                    case .search: search
                    }
                }
                .padding(Space.m)
            }
        }
        .background(Palette.sidebar)
    }

    private var contents: some View {
        ForEach(model.toc.flatMap { $0.flattened }, id: \.entry.id) { item in
            Button { model.go(to: item.entry) } label: {
                Text(item.entry.title)
                    .swFont(item.depth == 0 ? .bookTitle : .body)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, CGFloat(item.depth) * 14)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var bookmarks: some View {
        let marks = model.annotations.filter { $0.kind == .bookmark }
        return Group {
            if marks.isEmpty {
                Text("No bookmarks. Use the bookmark button or ⌘D to mark a page.").swFont(.caption).foregroundStyle(Palette.ink2)
            }
            ForEach(marks) { mark in
                AnnotationRow(annotation: mark, model: model)
            }
        }
    }

    private var highlights: some View {
        let marks = model.annotations.filter { $0.kind == .highlight }
        return Group {
            if marks.isEmpty {
                Text("No highlights. Select text, then choose Highlight or Note.").swFont(.caption).foregroundStyle(Palette.ink2)
            }
            ForEach(marks) { mark in
                AnnotationRow(annotation: mark, model: model)
            }
        }
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("Search in book", text: $model.searchQuery, prompt: Text("Search in book").foregroundStyle(Palette.ink3))
                .swField()
                .focused($searchFocused)
                .onSubmit { model.search() }
                .onAppear { searchFocused = true }
            if model.searching { ProgressLine(value: nil) }
            if !model.searchQuery.isEmpty && !model.searching {
                Text(model.searchHits.isEmpty ? "No matches." : (model.searchHits.count == 1 ? "1 match" : "\(model.searchHits.count)\(model.searchHits.count >= 500 ? "+" : "") matches"))
                    .swFont(.caption).foregroundStyle(Palette.ink2)
            }
            ForEach(model.searchHits) { hit in
                Button { model.go(to: hit) } label: {
                    Text("\(Text("…" + hit.before + " ").foregroundStyle(Palette.ink2))\(Text(hit.match).foregroundStyle(Palette.accentText).bold())\(Text(" " + hit.after + "…").foregroundStyle(Palette.ink2))")
                        .swFont(.caption)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Space.xs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Rule()
            }
        }
    }
}

struct AnnotationRow: View {
    let annotation: Annotation
    @Bindable var model: EPUBReaderModel
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button { model.go(to: annotation) } label: {
                HStack(alignment: .top, spacing: Space.s) {
                    Rectangle().fill(annotation.kind == .highlight ? Palette.ochre : Palette.accent).frame(width: 3)
                    Text(annotation.text.isEmpty ? "Bookmark" : annotation.text)
                        .swFont(.cardSmall)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if annotation.kind == .highlight {
                if model.editingNote == annotation.id || !annotation.note.isEmpty {
                    TextField("Note", text: $note, prompt: Text("Add a note").foregroundStyle(Palette.ink3), axis: .vertical)
                        .swField(.caption)
                        .onSubmit { model.updateNote(annotation.id, note: note); model.editingNote = nil }
                        .onAppear { note = annotation.note.trimmingCharacters(in: .whitespaces) }
                        .onChange(of: note) { _, n in model.updateNote(annotation.id, note: n) }
                }
            }
            HStack {
                Text(annotation.created.formatted(date: .abbreviated, time: .omitted)).swFont(.micro).foregroundStyle(Palette.ink3)
                Spacer()
                Button("Delete") { model.delete(annotation) }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
            }
        }
        .padding(.vertical, Space.s)
        Rule()
    }
}

// MARK: - Commands reach the focused reader

struct ReaderKey: FocusedValueKey { typealias Value = EPUBReaderModel }
extension FocusedValues {
    var reader: EPUBReaderModel? {
        get { self[ReaderKey.self] }
        set { self[ReaderKey.self] = newValue }
    }
}

// MARK: - PDF

struct PDFReader: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var document: PDFDocument?
    @State private var page = 0
    @State private var query = ""
    @State private var error: String?
    @State private var showOutline = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Spacer().frame(width: 70)
                IconButton(glyph: .contents, label: "Outline", isOn: showOutline) { showOutline.toggle() }
                Spacer()
                Text(book.title).swFont(.cardBody).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer()
                TextField("Find", text: $query, prompt: Text("Find").foregroundStyle(Palette.ink3))
                    .swField()
                    .frame(width: 180)
                    .onSubmit { NotificationCenter.default.post(name: .pdfFind, object: query) }
            }
            .padding(.horizontal, Space.s)
            .frame(height: 40)
            .gesture(WindowDragGesture())
            Rule()
            if let error {
                Text(error).swFont(.cardBody).foregroundStyle(Palette.ink).padding(Space.xxl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let document {
                HStack(spacing: 0) {
                    if showOutline, let outline = document.outlineRoot {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(0..<outline.numberOfChildren, id: \.self) { i in
                                    if let item = outline.child(at: i) {
                                        Button { if let dest = item.destination?.page { page = document.index(for: dest) } } label: {
                                            Text(item.label ?? "").swFont(.body).foregroundStyle(Palette.ink).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(Space.m)
                        }
                        .frame(width: 240)
                        .background(Palette.sidebar)
                        Rule(vertical: true)
                    }
                    PDFKitView(document: document, page: $page)
                }
            } else {
                ProgressLine(value: nil).frame(width: 160).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Spacer()
                Text("Page \(page + 1) of \(document?.pageCount ?? 0)").swFont(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
            }
            .padding(.horizontal, Space.l)
            .frame(height: 28)
        }
        .background(Palette.wall)
        .navigationTitle(book.title)
        .task {
            guard let store = app.store, let file = book.file(.pdf) else { return }
            let url = store.url(for: file)
            if !file.isManaged { _ = url.startAccessingSecurityScopedResource() }
            guard let doc = PDFDocument(url: url) else { error = "The PDF can't be opened. It may be damaged or moved."; return }
            if doc.isLocked { error = "This PDF is locked with a password, so Shelfwright can't show it."; return }
            document = doc
            page = await store.readingLocation(book.id)?.page ?? 0
        }
        .onChange(of: page) { _, p in
            guard let store = app.store, let doc = document else { return }
            let location = ReadingLocation(page: p, progress: Double(p + 1) / Double(max(1, doc.pageCount)))
            Task { if let b = try? await store.saveReadingLocation(location, for: book.id) { app.apply([b]) } }
        }
    }
}

extension Notification.Name { static let pdfFind = Notification.Name("ShelfwrightPDFFind") }

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = NSColor(Palette.wall)
        context.coordinator.view = view
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged), name: .PDFViewPageChanged, object: view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.find(_:)), name: .pdfFind, object: nil)
        DispatchQueue.main.async { if let p = document.page(at: page) { view.go(to: p) } }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if let current = view.currentPage, document.index(for: current) != page, let p = document.page(at: page) { view.go(to: p) }
    }

    final class Coordinator: NSObject {
        var page: Binding<Int>
        weak var view: PDFView?
        init(page: Binding<Int>) { self.page = page }

        @MainActor @objc func pageChanged() {
            guard let view, let current = view.currentPage, let doc = view.document else { return }
            page.wrappedValue = doc.index(for: current)
        }

        @MainActor @objc func find(_ note: Notification) {
            guard let view, let text = note.object as? String, !text.isEmpty, let doc = view.document else { return }
            let start = view.currentSelection
            if let found = doc.findString(text, fromSelection: start, withOptions: [.caseInsensitive]) ?? doc.findString(text, withOptions: [.caseInsensitive]).first {
                view.setCurrentSelection(found, animate: true)
                view.go(to: found)
            }
        }
    }
}

// MARK: - Comics

struct ComicReader: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var comic: ComicArchive?
    @State private var page = 0
    @State private var images: [Int: NSImage] = [:]
    @State private var spread = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Spacer().frame(width: 70)
                Text(book.title).swFont(.cardBody).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer()
                SWSegmented(options: [(false, "One Page", nil), (true, "Two Pages", nil)], selection: $spread, label: "Pages")
            }
            .padding(.horizontal, Space.s)
            .frame(height: 40)
            .gesture(WindowDragGesture())
            Rule()
            ZStack {
                Palette.ledge.opacity(0.92)
                if let error {
                    Text(error).swFont(.cardBody).foregroundStyle(Palette.card).padding(Space.xxl)
                } else {
                    HStack(spacing: 2) {
                        pageImage(page)
                        if spread && page + 1 < (comic?.pages.count ?? 0) { pageImage(page + 1) }
                    }
                    .padding(Space.m)
                }
                HStack {
                    Color.clear.contentShape(Rectangle()).onTapGesture { turn(-1) }
                    Spacer()
                    Color.clear.contentShape(Rectangle()).onTapGesture { turn(1) }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.rightArrow) { turn(1); return .handled }
            .onKeyPress(.leftArrow) { turn(-1); return .handled }
            .onKeyPress(.space) { turn(1); return .handled }
            HStack {
                Button("Previous") { turn(-1) }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true)).disabled(page == 0)
                Spacer()
                Text("Page \(page + 1) of \(comic?.pages.count ?? 0)").swFont(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
                Spacer()
                Button("Next") { turn(1) }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true)).disabled(page + 1 >= (comic?.pages.count ?? 0))
            }
            .padding(.horizontal, Space.l)
            .frame(height: 30)
        }
        .background(Palette.wall)
        .navigationTitle(book.title)
        .task {
            guard let store = app.store, let file = book.file(.cbz) else { return }
            let url = store.url(for: file)
            if !file.isManaged { _ = url.startAccessingSecurityScopedResource() }
            do {
                comic = try await Task.detached { try ComicArchive(url: url) }.value
                page = await store.readingLocation(book.id)?.page ?? 0
            } catch {
                self.error = "The comic can't be opened. It may be damaged."
            }
        }
        .onChange(of: page) { _, p in
            guard let store = app.store, let count = comic?.pages.count else { return }
            let location = ReadingLocation(page: p, progress: Double(p + 1) / Double(max(1, count)))
            Task { if let b = try? await store.saveReadingLocation(location, for: book.id) { app.apply([b]) } }
        }
    }

    private func turn(_ delta: Int) {
        guard let count = comic?.pages.count else { return }
        page = max(0, min(count - 1, page + delta * (spread ? 2 : 1)))
    }

    @ViewBuilder private func pageImage(_ index: Int) -> some View {
        Group {
            if let image = images[index] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .task(id: index) {
            guard images[index] == nil, let comic else { return }
            let image = await Task.detached { () -> NSImage? in
                guard let data = try? comic.page(index), let cg = ImageCodec.thumbnail(data, maxPixel: 2400) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            images[index] = image
            if images.count > 12 { images = images.filter { abs($0.key - page) < 6 } }
        }
        .accessibilityLabel("Page \(index + 1)")
    }
}
