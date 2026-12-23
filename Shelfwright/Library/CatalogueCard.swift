import ShelfwrightCore
import SwiftUI
import UniformTypeIdentifiers

/// The right panel: the selected book's catalogue card, an editor, or a batch editor.
struct CardPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.selectedBooks
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if selected.count == 1, let book = selected.first {
                    if model.isEditingCard {
                        CardEditor(book: book).id(book.id)
                    } else {
                        BookCardView(book: book)
                    }
                } else if selected.count > 1 {
                    BatchCard(books: selected)
                } else {
                    LibraryCard()
                }
            }
            .padding(Space.l)
            .padding(.top, 34)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.wall)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Catalogue card")
    }
}

/// Cover, the card itself, and actions.
struct BookCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .bottom, spacing: Space.m) {
                CoverView(book: book, height: 178)
                    .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in
                        CoverDrop.load(providers) { data in model.setCover(data, for: book.id, undoManager: undoManager) }
                        return true
                    }
                    .help("Drop an image here to change the cover")
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let progress = book.progress, progress > 0 {
                        Text(progress >= 0.98 ? "Finished" : "\(Int(progress * 100))% read")
                            .swFont(.caption).foregroundStyle(Palette.ochreText)
                        ProgressLine(value: progress, color: Palette.ochre).frame(width: 90)
                    }
                    RatingControl(rating: Binding(get: { book.metadata.rating }, set: { value in
                        var m = book.metadata
                        m.rating = value
                        model.updateMetadata([book.id: m], undoManager: undoManager, actionName: "Change Rating")
                    }), size: 14)
                }
            }
            CatalogueCard(book: book)
            actions
            notices
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button { ReaderOpener.open(book.id, model: model) } label: { GlyphLabel(glyph: .read, title: "Read") }
                    .buttonStyle(.swPrimary)
                    .disabled(book.isProtected)
                    .help(book.isProtected ? "Protected books can't be opened in Shelfwright." : "Open in the reader (Return)")
                Button { model.isEditingCard = true } label: { GlyphLabel(glyph: .edit, title: "Edit") }
                    .buttonStyle(.swSecondary)
                    .help("Edit details (⌘E)")
                Button { model.lookupBook = book.id } label: { GlyphLabel(glyph: .lookup, title: "Look Up") }
                    .buttonStyle(.swSecondary)
                    .help("Find details and a cover on Open Library (⌘L). Sends only the ISBN, or the title and author.")
            }
            HStack(spacing: Space.s) {
                SWMenuButton(title: "Convert", glyph: .convert) {
                    ConvertMenu(book: book).labelsHidden()
                }
                .disabled(book.isProtected)
                if !model.devices.readers.isEmpty {
                    SWMenuButton(title: "Send", glyph: .send) {
                        ForEach(model.devices.readers) { d in Button("To \(d.name)") { model.send([book.id], to: d) } }
                    }
                }
                SWMenuButton(title: "", glyph: .more) {
                    BookContextMenu(ids: [book.id])
                }
                .accessibilityLabel("More actions")
            }
        }
    }

    @ViewBuilder private var notices: some View {
        if book.isProtected {
            Notice(glyph: .lock, text: "\(book.protection?.explanation ?? "") Shelfwright keeps its details but can't open or convert it.", tint: Palette.accentText)
        }
        if book.hasPendingOriginal {
            Notice(glyph: .warning, text: "The file was changed. Its original is kept until you decide.", tint: Palette.warningText) {
                Button("Keep Changes") { model.keepWrittenChanges([book.id]) }.buttonStyle(SWButtonStyle(kind: .primary, compact: true))
                Button("Restore Original") { model.restoreOriginals([book.id]) }.buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
            }
        }
        if !book.files.contains(where: \.isManaged) {
            Text("Kept in its own folder, not copied into the library.")
                .swFont(.caption).foregroundStyle(Palette.ink3)
        }
    }
}

/// A library catalogue card: shelf mark, author heading, title paragraph with imprint, collation,
/// series, notes, ISBN, tracings, and the rod hole.
struct CatalogueCard: View {
    @Environment(AppModel.self) private var model
    let book: Book
    @State private var expanded = false

    var body: some View {
        let m = book.metadata
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Palette.cardRule).frame(height: 1.5).padding(.bottom, Space.m).accessibilityHidden(true)
            HStack(alignment: .top, spacing: Space.m) {
                // Shelf mark: the first letters of the author's surname over the year.
                VStack(alignment: .leading, spacing: 0) {
                    Text(shelfMark.0).font(.garamond(13.5, weight: 500))
                    Text(shelfMark.1).font(.garamond(13.5))
                }
                .foregroundStyle(Palette.ink2)
                .frame(width: 40, alignment: .leading)
                .accessibilityLabel("Shelf mark \(shelfMark.0) \(shelfMark.1)")
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(m.authors.first.map { AuthorName.sortKey($0) + "." } ?? "Unknown author.")
                        .swFont(.cardBody).fontWeight(.semibold)
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                    Text(titleParagraph)
                        .swFont(.cardBody)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(collation)
                        .swFont(.cardSmall)
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !m.series.isEmpty {
                        Button {
                            model.place = .seriesNamed(m.series)
                        } label: {
                            Text("(\(m.series)\(m.seriesIndex.map { " ; \(EPUBWriter.formatIndex($0))" } ?? ""))")
                                .swFont(.cardSmall).foregroundStyle(Palette.tealText)
                        }
                        .buttonStyle(.plain)
                        .help("Show the series")
                    }
                    if !m.summary.isEmpty {
                        Text(m.summary)
                            .swFont(.cardSmall)
                            .foregroundStyle(Palette.ink)
                            .lineLimit(expanded ? nil : 7)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        if m.summary.count > 340 {
                            Button(expanded ? "Less" : "More") { expanded.toggle() }
                                .buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                                .padding(.leading, -Space.s)
                        }
                    }
                    if !identifierLine.isEmpty {
                        Text(identifierLine).swFont(.cardSmall).foregroundStyle(Palette.ink2).textSelection(.enabled)
                    }
                    if !m.language.isEmpty {
                        Text("Text in \(Locale.current.localizedString(forIdentifier: m.language) ?? m.language).")
                            .swFont(.cardSmall).foregroundStyle(Palette.ink2)
                    }
                    tracings(m.tags)
                }
            }
            // The hole for the drawer rod.
            Circle()
                .strokeBorder(Palette.rule, lineWidth: 1.2)
                .frame(width: 13, height: 13)
                .frame(maxWidth: .infinity)
                .padding(.top, Space.l)
                .accessibilityHidden(true)
        }
        .padding(Space.l)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
        .shadow(color: Palette.shadow.opacity(0.06), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
    }

    private var shelfMark: (String, String) {
        let surname = AuthorName.surname(book.metadata.authors.first ?? book.title)
        let letters = String(surname.folded.filter(\.isLetter).prefix(3)).capitalized
        return (letters.isEmpty ? "—" : letters, book.metadata.year.map(String.init) ?? "n.d.")
    }

    private var titleParagraph: String {
        let m = book.metadata
        var s = m.title
        if !m.subtitle.isEmpty { s += " : \(m.subtitle.prefix(1).lowercased() + m.subtitle.dropFirst())" }
        if !m.authors.isEmpty { s += " / \(ListFormatter.localizedString(byJoining: m.authors))" }
        s += "."
        var imprint: [String] = []
        if !m.publisher.isEmpty { imprint.append(m.publisher) }
        if !m.published.isEmpty { imprint.append(m.published) }
        if !imprint.isEmpty { s += " — \(imprint.joined(separator: ", "))." }
        return s
    }

    private var collation: String {
        var parts: [String] = []
        if let pages = book.metadata.pageCount { parts.append("\(pages) p.") }
        parts.append(book.formats.map(\.displayName).joined(separator: ", "))
        parts.append(ByteCountFormatter.string(fromByteCount: book.totalSize, countStyle: .file))
        return parts.joined(separator: " ; ")
    }

    private var identifierLine: String {
        var parts: [String] = []
        if let isbn = book.metadata.isbn { parts.append("ISBN \(isbn)") }
        if let asin = book.metadata.identifiers["asin"] { parts.append("ASIN \(asin)") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func tracings(_ tags: [String]) -> some View {
        if !tags.isEmpty {
            FlowLayout(spacing: Space.xs) {
                ForEach(Array(tags.enumerated()), id: \.offset) { i, tag in
                    Button { model.place = .tag(tag) } label: {
                        Text("\(i + 1). \(tag).").swFont(.cardSmall).foregroundStyle(Palette.tealText)
                    }
                    .buttonStyle(.plain)
                    .help("Show books tagged \(tag)")
                }
            }
            .padding(.top, Space.xs)
        }
    }
}

/// Wraps its children onto lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += line + spacing; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - Editing one book

struct CardEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let book: Book
    @State private var draft: Draft

    struct Draft: Equatable {
        var title, subtitle, authors, series, seriesIndex, publisher, published, language, isbn, tags, summary: String
        var rating: Int

        init(_ m: BookMetadata) {
            title = m.title
            subtitle = m.subtitle
            authors = m.authors.joined(separator: "; ")
            series = m.series
            seriesIndex = m.seriesIndex.map(EPUBWriter.formatIndex) ?? ""
            publisher = m.publisher
            published = m.published
            language = m.language
            isbn = m.isbn ?? m.identifiers["isbn"] ?? ""
            tags = m.tags.joined(separator: ", ")
            summary = m.summary
            rating = m.rating
        }

        func apply(to m: BookMetadata) -> BookMetadata {
            var m = m
            m.title = title
            m.subtitle = subtitle
            m.authors = authors.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            m.series = series
            m.seriesIndex = Double(seriesIndex.replacingOccurrences(of: ",", with: "."))
            m.publisher = publisher
            m.published = published
            m.language = language
            let trimmed = isbn.trimmingCharacters(in: .whitespaces)
            m.identifiers["isbn"] = trimmed.isEmpty ? nil : (ISBN.normalize(trimmed) ?? trimmed)
            m.tags = tags.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            m.summary = summary
            m.rating = rating
            return m
        }
    }

    init(book: Book) {
        self.book = book
        _draft = State(initialValue: Draft(book.metadata))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .bottom, spacing: Space.m) {
                CoverView(book: book, height: 120)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Button("Choose Cover…") { chooseCover() }.buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
                    Button("Paste Cover") {
                        if let data = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff) {
                            model.setCover(data, for: book.id, undoManager: undoManager)
                        }
                    }
                    .buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                    if book.hasCover {
                        Button("Remove Cover") { model.setCover(nil, for: book.id, undoManager: undoManager) }
                            .buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                    }
                }
            }
            VStack(alignment: .leading, spacing: Space.m) {
                field("Title", $draft.title, style: .cardBody)
                field("Subtitle", $draft.subtitle)
                field("Authors", $draft.authors, hint: "Separate several with semicolons")
                HStack(spacing: Space.s) {
                    field("Series", $draft.series)
                    field("Number", $draft.seriesIndex).frame(width: 70)
                }
                HStack(spacing: Space.s) {
                    field("Publisher", $draft.publisher)
                    field("Date", $draft.published, hint: "1813 or 1813-01-28").frame(width: 110)
                }
                HStack(spacing: Space.s) {
                    field("Language", $draft.language, hint: "en, fr, de…").frame(width: 90)
                    field("ISBN", $draft.isbn)
                }
                field("Tags", $draft.tags, hint: "Separate with commas")
                VStack(alignment: .leading, spacing: Space.xs) {
                    label("Rating")
                    RatingControl(rating: $draft.rating, size: 16)
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    label("Description")
                    TextEditor(text: $draft.summary)
                        .font(.sw(.cardSmall))
                        .foregroundStyle(Palette.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .padding(Space.xs)
                        .background(RoundedRectangle(cornerRadius: Radius.field).fill(Palette.field))
                        .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Palette.control, lineWidth: Stroke.control))
                        .accessibilityLabel("Description")
                }
            }
            .padding(Space.l)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
            if let isbn = draft.isbn.isEmpty ? nil : draft.isbn, ISBN.normalize(isbn) == nil {
                Text("That ISBN doesn't check out. It will be saved as typed.").swFont(.caption).foregroundStyle(Palette.warningText)
            }
            HStack(spacing: Space.s) {
                Button("Cancel") { model.isEditingCard = false }
                    .buttonStyle(.swSecondary)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { save() }
                    .buttonStyle(.swPrimary)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help(draft.title.trimmingCharacters(in: .whitespaces).isEmpty ? "A book needs a title." : "Save (⌘S)")
            }
        }
    }

    private func save() {
        let updated = draft.apply(to: book.metadata)
        if updated != book.metadata {
            model.updateMetadata([book.id: updated], undoManager: undoManager)
        }
        model.isEditingCard = false
    }

    private func label(_ text: String) -> some View {
        Text(text).swFont(.micro).foregroundStyle(Palette.ink2)
    }

    private func field(_ title: String, _ value: Binding<String>, hint: String? = nil, style: TypeStyle = .body) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            label(title)
            TextField(title, text: value, prompt: Text(hint ?? "").foregroundStyle(Palette.ink3))
                .swField(style)
                .accessibilityLabel(title)
                .onSubmit { save() }
        }
    }

    private func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose an image for the cover of “\(book.title)”."
        panel.begin { response in
            guard response == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
            model.setCover(data, for: book.id, undoManager: undoManager)
        }
    }
}

enum CoverDrop {
    @MainActor static func load(_ providers: [NSItemProvider], completion: @escaping @MainActor (Data) -> Void) {
        guard let provider = providers.first else { return }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                if let data { Task { @MainActor in completion(data) } }
            }
        } else {
            loadURLs([provider]) { urls in
                if let url = urls.first, let data = try? Data(contentsOf: url) { completion(data) }
            }
        }
    }
}

// MARK: - Many books at once

struct BatchCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let books: [Book]
    @State private var authors = ""
    @State private var series = ""
    @State private var numberSeries = false
    @State private var publisher = ""
    @State private var published = ""
    @State private var language = ""
    @State private var addTags = ""
    @State private var removeTags = ""
    @State private var rating: Int = -1

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .bottom, spacing: -40) {
                ForEach(books.prefix(4)) { b in CoverView(book: b, height: 120).shadow(color: Palette.shadow.opacity(0.15), radius: 3, x: 2) }
            }
            .padding(.bottom, Space.xs)
            Text(books.count == 1 ? "1 book selected" : "\(books.count) books selected")
                .swFont(.cardTitle).foregroundStyle(Palette.ink)
            Text("Empty fields stay as they are. Changes apply to every selected book.")
                .swFont(.caption).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.m) {
                field("Authors", $authors, hint: common(\.authorLine))
                field("Series", $series, hint: common { $0.metadata.series })
                Toggle("Number them 1, 2, 3… in the current order", isOn: $numberSeries)
                    .toggleStyle(SWCheckboxStyle())
                    .swFont(.caption)
                    .disabled(series.isEmpty && common { $0.metadata.series }.isEmpty)
                HStack(spacing: Space.s) {
                    field("Publisher", $publisher, hint: common { $0.metadata.publisher })
                    field("Date", $published, hint: common { $0.metadata.published }).frame(width: 100)
                }
                field("Language", $language, hint: common { $0.metadata.language })
                field("Add tags", $addTags, hint: "Comma-separated")
                field("Remove tags", $removeTags, hint: "Comma-separated")
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Rating").swFont(.micro).foregroundStyle(Palette.ink2)
                    HStack {
                        RatingControl(rating: Binding(get: { max(0, rating) }, set: { rating = $0 }), size: 16)
                        if rating >= 0 {
                            Button("Keep each") { rating = -1 }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                        }
                    }
                }
            }
            .padding(Space.l)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
            HStack {
                Button("Apply to \(books.count) Books") { apply() }
                    .buttonStyle(.swPrimary)
                    .disabled(!hasChanges)
                    .help(hasChanges ? "" : "Fill in a field to change it for every selected book.")
                Spacer()
            }
            Rule().padding(.vertical, Space.xs)
            VStack(alignment: .leading, spacing: Space.s) {
                if books.contains(where: { $0.file(.epub) != nil }) {
                    Button("Write Details into EPUB Files") { model.writeDetails(books.map(\.id)) }
                        .buttonStyle(.swSecondary)
                        .help("Saves the details inside each EPUB. Originals are kept until you keep the changes.")
                }
                let pending = books.filter(\.hasPendingOriginal)
                if !pending.isEmpty {
                    Notice(glyph: .warning, text: pending.count == 1 ? "1 file was changed and its original is kept." : "\(pending.count) files were changed and their originals are kept.", tint: Palette.warningText) {
                        Button("Keep Changes") { model.keepWrittenChanges(pending.map(\.id)) }.buttonStyle(SWButtonStyle(kind: .primary, compact: true))
                        Button("Restore Originals") { model.restoreOriginals(pending.map(\.id)) }.buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
                    }
                }
                if !model.devices.readers.isEmpty {
                    SWMenuButton(title: "Send \(books.count) Books", glyph: .send) {
                        ForEach(model.devices.readers) { d in Button("To \(d.name)") { model.send(books.map(\.id), to: d) } }
                    }
                }
                Button("Remove \(books.count) Books…") { BookActions.confirmRemove(books.map(\.id), model: model) }
                    .buttonStyle(.swQuiet)
            }
        }
    }

    private var hasChanges: Bool {
        !authors.isEmpty || !series.isEmpty || numberSeries || !publisher.isEmpty || !published.isEmpty || !language.isEmpty
            || !addTags.isEmpty || !removeTags.isEmpty || rating >= 0
    }

    private func common(_ value: (Book) -> String) -> String {
        let values = Set(books.map(value))
        if values.count == 1, let v = values.first, !v.isEmpty { return v }
        return values.count > 1 ? "Mixed" : ""
    }

    private func field(_ title: String, _ value: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).swFont(.micro).foregroundStyle(Palette.ink2)
            TextField(title, text: value, prompt: Text(hint.isEmpty ? "Keep" : hint).foregroundStyle(Palette.ink3))
                .swField()
                .accessibilityLabel(title)
        }
    }

    private func apply() {
        let add = addTags.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let remove = Set(removeTags.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces).folded })
        var changes: [BookID: BookMetadata] = [:]
        for (i, book) in books.enumerated() {
            var m = book.metadata
            if !authors.isEmpty { m.authors = authors.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) } }
            if !series.isEmpty { m.series = series }
            if numberSeries { m.seriesIndex = Double(i + 1) }
            if !publisher.isEmpty { m.publisher = publisher }
            if !published.isEmpty { m.published = published }
            if !language.isEmpty { m.language = language }
            m.tags = m.tags.filter { !remove.contains($0.folded) } + add.filter { a in !m.tags.contains { $0.folded == a.folded } }
            if rating >= 0 { m.rating = rating }
            if m != book.metadata { changes[book.id] = m }
        }
        model.updateMetadata(changes, undoManager: undoManager, actionName: "Edit \(changes.count) Books")
        model.banner = Banner(text: changes.count == 1 ? "Updated 1 book." : "Updated \(changes.count) books.", tone: .success)
        authors = ""; series = ""; numberSeries = false; publisher = ""; published = ""; language = ""; addTags = ""; removeTags = ""; rating = -1
    }
}

/// With nothing selected: a card about the library.
struct LibraryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let books = Array(model.books.values)
        let authors = Set(books.flatMap(\.metadata.authors)).count
        let series = Set(books.map(\.metadata.series).filter { !$0.isEmpty }).count
        let size = books.reduce(Int64(0)) { $0 + $1.totalSize }
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.s) {
                Rectangle().fill(Palette.cardRule).frame(height: 1.5).padding(.bottom, Space.xs)
                Text("Your library").swFont(.cardTitle).foregroundStyle(Palette.ink)
                Text("\(books.count.formatted()) \(books.count == 1 ? "book" : "books") by \(authors.formatted()) \(authors == 1 ? "author" : "authors")\(series > 0 ? ", in \(series) series" : "").")
                    .swFont(.cardBody).foregroundStyle(Palette.ink)
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file) + " on disk.")
                    .swFont(.cardSmall).foregroundStyle(Palette.ink2)
                if let folder = model.libraryFolder {
                    Text(model.usesDefaultLibraryFolder ? "Books are kept inside Shelfwright. Choose a folder in Settings." : "Books are kept in “\(folder.lastPathComponent)”.")
                        .swFont(.cardSmall).foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
            Text("Select a book to see its card. Select several to edit them together.")
                .swFont(.caption).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
