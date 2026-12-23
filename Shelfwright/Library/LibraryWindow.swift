import ShelfwrightCore
import SwiftUI
import UniformTypeIdentifiers

/// The library window: the index (sidebar), the shelf or list, and the catalogue card.
struct LibraryWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let roomForCard = geo.size.width >= (model.showSidebar ? Metrics.sidebarWidth : 0) + 380 + Metrics.cardWidth
            layout(roomForCard: roomForCard)
        }
        .animation(Motion.animation(Motion.panel, reduceMotion: reduceMotion), value: model.showSidebar)
        .animation(Motion.animation(Motion.panel, reduceMotion: reduceMotion), value: model.showCard)
        .background(Palette.wall.ignoresSafeArea())
        .environment(\.textScale, model.textSize.scale)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Radius.sheet)
                    .strokeBorder(Palette.focus, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadURLs(providers) { urls in model.addBooks(urls) }
            return true
        }
        .alert(item: $model.alert) { content in
            Alert(title: Text(content.title), message: Text(content.message))
        }
        .sheet(item: Binding(get: { model.lookupBook.map(LookupTarget.init) }, set: { model.lookupBook = $0?.id })) { target in
            LookupSheet(bookID: target.id)
        }
        .sheet(isPresented: Binding(get: { !model.protectedNotice.isEmpty }, set: { if !$0 { model.protectedNotice = [] } })) {
            ProtectedSheet(books: model.protectedNotice)
        }
        .sheet(isPresented: Binding(get: { model.tidyReport != nil }, set: { if !$0 { model.tidyReport = nil } })) {
            TidyReportSheet()
        }
    }

    @ViewBuilder private func layout(roomForCard: Bool) -> some View {
        HStack(spacing: 0) {
            if model.showSidebar {
                Sidebar()
                    .frame(width: Metrics.sidebarWidth)
                    .transition(.move(edge: .leading))
                Rule(vertical: true)
            }
            VStack(spacing: 0) {
                LibraryHeader()
                Rule()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                FooterStrip()
            }
            .frame(minWidth: 420)
            if model.showCard && roomForCard && !model.place.isIndex && !isDevicePlace {
                Rule(vertical: true)
                CardPanel()
                    .frame(width: Metrics.cardWidth)
                    .transition(.move(edge: .trailing))
            }
        }
    }

    private var isDevicePlace: Bool {
        if case .device = model.place { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        if !model.isLoaded {
            LoadingState()
        } else if let error = model.loadError {
            ErrorState(message: error)
        } else if model.books.isEmpty && !isDevicePlace {
            EmptyLibraryState()
        } else {
            switch model.place {
            case .authors, .series, .tags:
                IndexView()
            case .device(let id):
                if let device = model.devices.readers.first(where: { $0.id == id }) {
                    DeviceView(device: device)
                } else {
                    PlaceEmptyState(title: "The e-reader isn't connected", message: "Plug it in again to send books to it.")
                }
            default:
                if model.visible.isEmpty {
                    NoBooksHere()
                } else if model.viewMode == .shelf {
                    ShelfView()
                } else {
                    BookListView()
                }
            }
        }
    }
}

struct LookupTarget: Identifiable { let id: BookID }

/// File URLs from dropped item providers.
func loadURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let lock = NSLock()
    nonisolated(unsafe) var urls: [URL] = []
    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url { lock.lock(); urls.append(url); lock.unlock() }
            group.leave()
        }
    }
    group.notify(queue: .main) {
        let result = urls
        MainActor.assumeIsolated { completion(result) }
    }
}

// MARK: - Header

struct LibraryHeader: View {
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool
    @Environment(\.textScale) private var scale

    var body: some View {
        @Bindable var model = model
        HStack(alignment: .center, spacing: Space.m) {
            if !model.showSidebar {
                Spacer().frame(width: 64)   // room for the window buttons
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(model.placeTitle)
                    .swFont(.display)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .swFont(.caption)
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: Space.m)
            searchField
            if !model.place.isIndex {
                SWSegmented(options: [(ViewMode.shelf, "", Glyph.shelf), (ViewMode.list, "", Glyph.list)],
                            selection: $model.viewMode, label: "View as")
                    .help("Shelf or list (⌘1, ⌘2)")
                ArrangeMenu()
            }
            ViewThatFits(in: .horizontal) {
                addButton(title: "Add Books")
                addButton(title: nil)
            }
            if !model.place.isIndex {
                IconButton(glyph: .card, label: model.showCard ? "Hide Catalogue Card" : "Show Catalogue Card", isOn: model.showCard) {
                    model.showCard.toggle()
                }
            }
        }
        .padding(.leading, Space.xl)
        .padding(.trailing, Space.l)
        .frame(height: Metrics.headerHeight)
        .background(Palette.wall)
        .gesture(WindowDragGesture())
        .onChange(of: model.searchFocusRequest) { searchFocused = true }
    }

    private func addButton(title: String?) -> some View {
        Button {
            NSApp.sendAction(#selector(AppDelegate.addBooks(_:)), to: nil, from: nil)
        } label: {
            if let title { GlyphLabel(glyph: .add, title: title) } else { GlyphView(.add, size: 14) }
        }
        .buttonStyle(.swPrimary)
        .fixedSize()
        .accessibilityLabel("Add Books")
        .help("Add books from files or a folder (⌘O)")
    }

    private var subtitle: String {
        if model.place.isIndex {
            let n = model.indexEntries.count
            let noun = model.place == .authors ? (n == 1 ? "author" : "authors") : model.place == .series ? "series" : (n == 1 ? "tag" : "tags")
            return "\(n.formatted()) \(noun)"
        }
        if case .device(let id) = model.place, let device = model.devices.readers.first(where: { $0.id == id }) {
            return device.kind.displayName
        }
        let n = model.visible.count
        let books = n == 1 ? "1 book" : "\(n.formatted()) books"
        if !model.searchText.isEmpty { return n == 1 ? "1 match" : "\(n.formatted()) matches" }
        if model.place == .duplicates { return "\(model.duplicateGroups.count) groups · \(books)" }
        return books
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: Space.xs + 2) {
            GlyphView(.search, size: 14, color: Palette.ink3)
            TextField("Search", text: $model.searchText, prompt: Text(model.place.isIndex ? "Filter names" : "Search titles, authors, tags…").foregroundStyle(Palette.ink3))
                .textFieldStyle(.plain)
                .font(.sw(.body, scale: scale))
                .foregroundStyle(Palette.ink)
                .focused($searchFocused)
                .onSubmit { searchFocused = false }
                .onKeyPress(.escape) {
                    model.searchText = ""
                    searchFocused = false
                    return .handled
                }
            if !model.searchText.isEmpty {
                Button { model.searchText = "" } label: { GlyphView(.close, size: 11, color: Palette.ink2) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                if !model.place.isIndex {
                    Button("Save") { promptSaveSearch() }
                        .buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                        .help("Save this search in the sidebar")
                }
            }
        }
        .padding(.horizontal, Space.s)
        .frame(minWidth: 120, idealWidth: 250 * scale, maxWidth: 250 * scale)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: Radius.field).fill(Palette.field))
        .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(searchFocused ? Palette.focus : Palette.control, lineWidth: searchFocused ? Stroke.focus : Stroke.control))
        .focusEffectDisabled()
        .help("Search (⌘F). Try author:austen, tag:mystery, format:pdf, year:<1900, missing:cover")
    }

    private func promptSaveSearch() {
        let query = model.searchText
        TextPrompt.ask(title: "Save Search", message: "The search “\(query)” will appear in the sidebar and update as your library changes.",
                       placeholder: "Name", initial: query) { name in
            model.saveSearch(named: name, query: query)
        }
    }
}

/// Group, sort and shelf style, in one menu.
struct ArrangeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        SWMenuButton(title: "Arrange", glyph: .sort) {
            if model.viewMode == .shelf {
                Picker("Shelve By", selection: $model.grouping) {
                    ForEach(Grouping.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Shelf Shows", selection: $model.shelfStyle) {
                    Text("Spines").tag(ShelfStyle.spines)
                    Text("Covers").tag(ShelfStyle.covers)
                }
            }
            Picker("Sort By", selection: $model.sort) {
                ForEach(SortKey.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Reverse Order", isOn: Binding(get: { !model.sortAscending }, set: { model.sortAscending = !$0 }))
        }
        .help("Shelve, sort and show")
    }
}

// MARK: - Footer

/// Progress for running work and short messages, along the bottom of the shelf.
struct FooterStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let job = model.jobs.first {
            VStack(spacing: 0) {
                Rule()
                HStack(spacing: Space.m) {
                    Text(job.title).swFont(.control).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(job.detail).swFont(.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                    ProgressLine(value: job.progress).frame(maxWidth: 220)
                    if model.jobs.count > 1 {
                        Text("+\(model.jobs.count - 1) more").swFont(.caption).foregroundStyle(Palette.ink2)
                    }
                    Spacer()
                    if model.importTask != nil, job.title.hasPrefix("Adding") || job.title.hasPrefix("Importing") {
                        Button("Stop") { model.importTask?.cancel() }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                    }
                }
                .padding(.horizontal, Space.l)
                .frame(height: 34)
            }
            .background(Palette.wall)
            .accessibilityElement(children: .combine)
        } else if let banner = model.banner {
            VStack(spacing: 0) {
                Rule()
                HStack(spacing: Space.s) {
                    GlyphView(banner.tone == .warning ? .warning : .check, size: 13,
                              color: banner.tone == .warning ? Palette.warningText : (banner.tone == .success ? Palette.successText : Palette.ink2))
                    Text(banner.text).swFont(.caption).foregroundStyle(Palette.ink).lineLimit(2)
                    Spacer()
                    Button { model.banner = nil } label: { GlyphView(.close, size: 11) }
                        .buttonStyle(SWIconButtonStyle(size: 22))
                        .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, Space.l)
                .frame(minHeight: 34)
            }
            .background(Palette.wall)
            .task(id: banner.id) {
                try? await Task.sleep(for: .seconds(10))
                if model.banner?.id == banner.id { model.banner = nil }
            }
        }
    }
}

// MARK: - Simple prompts

/// A small system alert with a text field (names for collections and saved searches).
@MainActor
enum TextPrompt {
    static func ask(title: String, message: String, placeholder: String, initial: String = "", action: String = "Save", completion: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = placeholder
        field.stringValue = initial
        alert.accessoryView = field
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if response == .alertFirstButtonReturn, !name.isEmpty { completion(name) }
        }
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window, completionHandler: handler) } else { handler(alert.runModal()) }
    }

    static func confirm(title: String, message: String, action: String, destructive: Bool = true, completion: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let button = alert.addButton(withTitle: action)
        button.hasDestructiveAction = destructive
        alert.addButton(withTitle: "Cancel")
        let handler: (NSApplication.ModalResponse) -> Void = { if $0 == .alertFirstButtonReturn { completion() } }
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window, completionHandler: handler) } else { handler(alert.runModal()) }
    }
}
