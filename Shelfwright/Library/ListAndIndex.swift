import ShelfwrightCore
import SwiftUI

/// The list view: sortable columns over every detail.
struct BookListView: View {
    @Environment(AppModel.self) private var model
    @State private var order: [KeyPathComparator<BookRow>] = []

    var body: some View {
        @Bindable var model = model
        let rows = model.visible.map(BookRow.init)
        Table(rows, selection: $model.selection, sortOrder: $order) {
            TableColumn("Title", value: \.titleKey) { row in
                HStack(spacing: Space.s) {
                    if row.book.isProtected { GlyphView(.lock, size: 11, color: Palette.ink3) }
                    Text(row.book.title).swFont(.bookTitle).foregroundStyle(Palette.ink).lineLimit(1)
                }
            }
            .width(min: 180, ideal: 300)
            TableColumn("Author", value: \.authorKey) { row in
                Text(row.book.authorLine).swFont(.body).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            .width(min: 120, ideal: 180)
            TableColumn("Series", value: \.seriesKey) { row in
                Text(row.seriesText).swFont(.body).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            .width(min: 80, ideal: 150)
            TableColumn("Formats", value: \.formatsText) { row in
                Text(row.formatsText).swFont(.caption).foregroundStyle(Palette.ink2)
            }
            .width(min: 60, ideal: 90)
            TableColumn("Published", value: \.published) { row in
                Text(row.published).swFont(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Added", value: \.added) { row in
                Text(row.book.addedAt.formatted(date: .abbreviated, time: .omitted)).swFont(.caption).foregroundStyle(Palette.ink2)
            }
            .width(min: 70, ideal: 100)
            TableColumn("Rating", value: \.rating) { row in
                RatingControl(rating: .constant(row.book.metadata.rating), size: 11, editable: false)
            }
            .width(min: 70, ideal: 76)
            TableColumn("Read", value: \.progress) { row in
                Text(row.progress > 0 ? "\(Int(row.progress * 100))%" : "").swFont(.caption).monospacedDigit().foregroundStyle(Palette.ink2)
            }
            .width(min: 40, ideal: 50)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(Palette.wall)
        .contextMenu(forSelectionType: BookID.self) { ids in
            BookContextMenu(ids: Array(ids))
        } primaryAction: { ids in
            if let id = ids.first { ReaderOpener.open(id, model: model) }
        }
        .onChange(of: order) { _, new in
            guard let first = new.first else { return }
            let ascending = first.order == .forward
            switch first.keyPath {
            case \BookRow.titleKey: model.sort = .title
            case \BookRow.authorKey: model.sort = .author
            case \BookRow.seriesKey: model.sort = .series
            case \BookRow.published: model.sort = .published
            case \BookRow.added: model.sort = .added
            case \BookRow.rating: model.sort = .rating
            case \BookRow.progress: model.sort = .lastRead
            default: break
            }
            model.sortAscending = ascending
        }
        .onChange(of: model.selection) { _, s in if let first = s.first, s.count == 1 { model.focusedBook = first } }
        .onKeyPress(.space) {
            if let id = model.selection.first { ReaderOpener.open(id, model: model); return .handled }
            return .ignored
        }
        .onDeleteCommand { BookActions.confirmRemove(Array(model.selection), model: model) }
    }
}

struct BookRow: Identifiable {
    let book: Book
    var id: BookID { book.id }
    var titleKey: String { AppModel.titleSortKey(book.metadata.title) }
    var authorKey: String { (book.metadata.authors.first.map(AuthorName.sortKey) ?? "~").folded }
    var seriesKey: String { book.metadata.series.isEmpty ? "~" : book.metadata.series.folded }
    var seriesText: String {
        book.metadata.series.isEmpty ? "" : book.metadata.series + (book.metadata.seriesIndex.map { " \(EPUBWriter.formatIndex($0))" } ?? "")
    }
    var formatsText: String { book.formats.map(\.displayName).joined(separator: ", ") }
    var published: String { book.metadata.published }
    var added: Date { book.addedAt }
    var rating: Int { book.metadata.rating }
    var progress: Double { book.progress ?? 0 }
}

/// Authors, series and tags as a typeset index: letter headings, names and counts in columns.
struct IndexView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sections = sectioned(model.indexEntries)
        ScrollView {
            if sections.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(model.searchText.isEmpty ? emptyText : "No names match “\(model.searchText)”.")
                        .swFont(.cardBody).foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.xxl)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: Space.xxl, alignment: .top)], alignment: .leading, spacing: Space.xl) {
                ForEach(sections, id: \.letter) { section in
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(section.letter)
                            .swFont(.indexLetter)
                            .foregroundStyle(Palette.accentText)
                            .accessibilityAddTraits(.isHeader)
                        Rule().padding(.bottom, Space.xs)
                        ForEach(section.entries, id: \.name) { entry in
                            IndexEntryRow(name: entry.name, count: entry.count)
                        }
                    }
                }
            }
            .padding(.horizontal, Space.xxl)
            .padding(.vertical, Space.xl)
        }
        .scrollContentBackground(.hidden)
    }

    private var emptyText: String {
        switch model.place {
        case .series: "No books are in a series yet. Add a series on a book's catalogue card."
        case .tags: "No books have tags yet. Add tags on a book's catalogue card."
        default: "No authors yet."
        }
    }

    private func sectioned(_ entries: [(name: String, count: Int)]) -> [(letter: String, entries: [(name: String, count: Int)])] {
        var order: [String] = []
        var map: [String: [(name: String, count: Int)]] = [:]
        for e in entries {
            let key = model.place == .authors ? AuthorName.sortKey(e.name) : AppModel.titleSortKey(e.name)
            var letter = key.first.map { String($0).uppercased() } ?? "#"
            if letter.rangeOfCharacter(from: .letters) == nil { letter = "#" }
            letter = letter.folding(options: .diacriticInsensitive, locale: nil)
            if map[letter] == nil { order.append(letter) }
            map[letter, default: []].append(e)
        }
        return order.map { ($0, map[$0] ?? []) }
    }
}

struct IndexEntryRow: View {
    @Environment(AppModel.self) private var model
    let name: String
    let count: Int
    @State private var hovering = false

    var body: some View {
        Button {
            switch model.place {
            case .authors: model.place = .author(name)
            case .series: model.place = .seriesNamed(name)
            default: model.place = .tag(name)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(model.place == .authors ? AuthorName.sortKey(name) : name)
                    .swFont(.indexEntry)
                    .foregroundStyle(hovering ? Palette.accentText : Palette.ink)
                    .lineLimit(1)
                // Leader dots, as in a printed index.
                Text(String(repeating: " .", count: 60))
                    .font(.garamond(13))
                    .foregroundStyle(Palette.rule)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityHidden(true)
                Text(count.formatted())
                    .font(.garamond(15))
                    .foregroundStyle(Palette.ink2)
                    .layoutPriority(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(name), \(count) \(count == 1 ? "book" : "books")")
    }
}

// MARK: - States

struct LoadingState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Opening your library…").swFont(.cardBody).foregroundStyle(Palette.ink2)
            ProgressLine(value: nil).frame(width: 180)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Space.xxl)
    }
}

struct ErrorState: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("The library can't be opened").swFont(.cardTitle).foregroundStyle(Palette.ink)
            Text(message).swFont(.cardBody).foregroundStyle(Palette.ink2).frame(maxWidth: 460, alignment: .leading)
            Text("Your books and their files are untouched.").swFont(.caption).foregroundStyle(Palette.ink2)
            HStack {
                Button("Show Library Folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([AppModel.supportFolder(profile: model.profile)])
                }
                .buttonStyle(.swSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Space.xxl)
    }
}

/// The first view of an empty library: an empty shelf, what to do, and the three ways to start.
struct EmptyLibraryState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: Radius.spine)
                        .strokeBorder(Palette.rule, style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .frame(width: [30, 24, 38, 28, 34][i], height: [150, 178, 162, 186, 156][i])
                }
            }
            .accessibilityHidden(true)
            Rectangle().fill(Palette.ledge).frame(width: 420, height: Stroke.ledge)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Your shelves are empty")
                    .swFont(.cardTitle)
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Drag EPUB, PDF, MOBI, AZW3 or CBZ files onto this window, or add a folder of books.")
                    .swFont(.cardBody)
                    .foregroundStyle(Palette.ink2)
                    .frame(maxWidth: 440, alignment: .leading)
                HStack(spacing: Space.s) {
                    Button("Add Books…") { NSApp.sendAction(#selector(AppDelegate.addBooks(_:)), to: nil, from: nil) }
                        .buttonStyle(.swPrimary)
                    Button("Import calibre Library…") { NSApp.sendAction(#selector(AppDelegate.importCalibre(_:)), to: nil, from: nil) }
                        .buttonStyle(.swSecondary)
                    Button("Watch a Folder…") { NSApp.sendAction(#selector(AppDelegate.chooseWatchFolder(_:)), to: nil, from: nil) }
                        .buttonStyle(.swSecondary)
                }
                .padding(.top, Space.s)
            }
            .padding(.top, Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.xxl)
        .padding(.top, Space.xxl + Space.l)
    }
}

/// When a place or a search has no books.
struct NoBooksHere: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.searchText.isEmpty {
            PlaceEmptyState(title: "No books match “\(model.searchText)”", message: "Check the spelling, or search one field, such as author:carroll or tag:poetry.") {
                Button("Clear Search") { model.searchText = "" }.buttonStyle(.swSecondary)
            }
        } else {
            switch model.place {
            case .reading: PlaceEmptyState(title: "Nothing in progress", message: "Books you've started reading appear here until you finish them.")
            case .recent: PlaceEmptyState(title: "Nothing added lately", message: "Books added in the last 30 days appear here.")
            case .collection: PlaceEmptyState(title: "This collection is empty", message: "Drag books onto it in the sidebar, or use Add to Collection on a book.")
            case .saved: PlaceEmptyState(title: "No books match this search", message: "It updates as your library changes.")
            case .duplicates: PlaceEmptyState(title: "No duplicates", message: "No two books share a file, an ISBN, or a title and author.")
            case .missingCovers: PlaceEmptyState(title: "Every book has a cover", message: "")
            case .missingDetails: PlaceEmptyState(title: "Every book has its details", message: "Title, author, language, date and description are filled in for all of them.")
            default: PlaceEmptyState(title: "No books here", message: "")
            }
        }
    }
}

struct PlaceEmptyState<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).swFont(.cardTitle).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            if !message.isEmpty {
                Text(message).swFont(.cardBody).foregroundStyle(Palette.ink2).frame(maxWidth: 460, alignment: .leading)
            }
            HStack { actions }.padding(.top, Space.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Space.xxl)
    }
}

extension PlaceEmptyState where Actions == EmptyView {
    init(title: String, message: String) {
        self.title = title
        self.message = message
        actions = EmptyView()
    }
}

// MARK: - E-reader

/// A connected reader: what's on it, free space, and sending.
struct DeviceView: View {
    @Environment(AppModel.self) private var model
    let device: ReaderDevice
    @State private var files: [String] = []
    @State private var free: Int64?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(spacing: Space.m) {
                    Text("\(device.kind.displayName) · books go in \(device.booksFolderName.isEmpty ? "the top folder" : "“\(device.booksFolderName)”") as \(device.kind.formats.map(\.displayName).prefix(2).joined(separator: " or "))")
                        .swFont(.caption).foregroundStyle(Palette.ink2)
                    if let free { Text("· \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free").swFont(.caption).foregroundStyle(Palette.ink2) }
                }
                HStack(spacing: Space.s) {
                    Button("Send \(model.selection.isEmpty ? "Selected Books" : (model.selection.count == 1 ? "1 Selected Book" : "\(model.selection.count) Selected Books"))") {
                        model.send(Array(model.selection), to: device)
                    }
                    .buttonStyle(.swPrimary)
                    .disabled(model.selection.isEmpty)
                    .help(model.selection.isEmpty ? "Select books in All Books first, or drag them onto the reader in the sidebar." : "Copies the books, converting them if the reader needs another format.")
                    Button("Eject") {
                        try? model.devices.eject(device)
                        model.place = .all
                    }
                    .buttonStyle(.swSecondary)
                    Button("Forget This Reader") {
                        model.devices.forget(device)
                        model.place = .all
                    }
                    .buttonStyle(.swQuiet)
                }
                Text(files.isEmpty ? "No books on this reader yet." : (files.count == 1 ? "1 book on the reader" : "\(files.count) books on the reader"))
                    .swFont(.shelfLabel).tracking(0.6).foregroundStyle(Palette.ink)
                    .padding(.top, Space.m)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(files, id: \.self) { name in
                        HStack {
                            Text((name as NSString).deletingPathExtension).swFont(.bookTitle).foregroundStyle(Palette.ink)
                            Spacer()
                            Text((name as NSString).pathExtension.uppercased()).swFont(.micro).foregroundStyle(Palette.ink3)
                        }
                        .padding(.vertical, Space.xs + 2)
                        Rule()
                    }
                }
                .frame(maxWidth: 640)
            }
            .padding(.horizontal, Space.xxl)
            .padding(.vertical, Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(device.id)-\(model.jobs.count)") {
            let device = device
            let result = await Task.detached { (DeviceSender.booksOnDevice(device).sorted(), DeviceSender.freeSpace(device)) }.value
            files = result.0
            free = result.1
        }
    }
}
