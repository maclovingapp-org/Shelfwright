import ShelfwrightCore
import SwiftUI

/// Looks a book up on Open Library and shows a comparison before anything changes.
struct LookupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    let bookID: BookID

    enum Phase { case searching, results, failed(String) }
    @State private var phase = Phase.searching
    @State private var candidates: [LookupCandidate] = []
    @State private var chosen: LookupCandidate.ID?
    @State private var fields: Set<MetadataField> = []
    @State private var coverData: Data?
    @State private var useCover = false
    @State private var loadingCover = false

    var body: some View {
        let book = model.books[bookID]
        SWSheet(title: "Look Up on Open Library", subtitle: sentDescription(book)) {
            content(book)
                .frame(width: 720, height: 460)
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(.swSecondary).keyboardShortcut(.cancelAction)
            Button(applyTitle) { apply(book) }
                .buttonStyle(.swPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(fields.isEmpty && !useCover)
        }
        .task { await search(book) }
    }

    private var applyTitle: String {
        let n = fields.count + (useCover ? 1 : 0)
        return n == 0 ? "Use Selected" : (n == 1 ? "Use 1 Change" : "Use \(n) Changes")
    }

    private func sentDescription(_ book: Book?) -> String {
        guard let m = book?.metadata else { return "" }
        if let isbn = m.isbn { return "Sends only the ISBN \(isbn) to openlibrary.org." }
        return "Sends only the title and author (“\(m.title)”, \(m.authors.first ?? "no author")) to openlibrary.org."
    }

    @ViewBuilder private func content(_ book: Book?) -> some View {
        switch phase {
        case .searching:
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Searching…").swFont(.cardBody).foregroundStyle(Palette.ink2)
                ProgressLine(value: nil).frame(width: 200)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Space.xl)
        case .failed(let message):
            VStack(alignment: .leading, spacing: Space.m) {
                Text(message).swFont(.cardBody).foregroundStyle(Palette.ink)
                Button("Try Again") { Task { await search(book) } }.buttonStyle(.swSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Space.xl)
        case .results:
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(candidates) { c in
                            Button { select(c, book: book) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.metadata.title).swFont(.bookTitle).foregroundStyle(Palette.ink).lineLimit(2)
                                    Text([c.metadata.authors.first, c.metadata.published.isEmpty ? nil : c.metadata.published, c.metadata.publisher.isEmpty ? nil : c.metadata.publisher]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .swFont(.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                                }
                                .padding(Space.s)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: Radius.control).fill(chosen == c.id ? Palette.selectedRow : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen == c.id ? .isSelected : [])
                        }
                    }
                    .padding(Space.s)
                }
                .frame(width: 230)
                Rule(vertical: true)
                if let book, let candidate = candidates.first(where: { $0.id == chosen }) {
                    comparison(book, candidate)
                }
            }
        }
    }

    private func comparison(_ book: Book, _ candidate: LookupCandidate) -> some View {
        let differences = MetadataField.differences(current: book.metadata, candidate: candidate.metadata)
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .top, spacing: Space.l) {
                    VStack(spacing: Space.xs) {
                        CoverView(book: book, height: 120)
                        Text("Now").swFont(.micro).foregroundStyle(Palette.ink2)
                    }
                    VStack(spacing: Space.xs) {
                        ZStack {
                            if let coverData, let image = NSImage(data: coverData) {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            } else {
                                RoundedRectangle(cornerRadius: Radius.cover).strokeBorder(Palette.rule, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                Text(loadingCover ? "Loading…" : "No cover").swFont(.caption).foregroundStyle(Palette.ink3)
                            }
                        }
                        .frame(width: 80, height: 120)
                        Text("Open Library").swFont(.micro).foregroundStyle(Palette.ink2)
                    }
                    if coverData != nil {
                        Toggle("Use this cover", isOn: $useCover).toggleStyle(SWCheckboxStyle()).swFont(.caption)
                    }
                }
                if differences.isEmpty {
                    Text("This edition matches the book's details.").swFont(.cardBody).foregroundStyle(Palette.ink2)
                } else {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.m, verticalSpacing: Space.s) {
                        GridRow {
                            Text("")
                            Text("Now").swFont(.micro).foregroundStyle(Palette.ink2)
                            Text("Open Library").swFont(.micro).foregroundStyle(Palette.ink2)
                        }
                        ForEach(differences) { field in
                            GridRow {
                                Toggle(field.label, isOn: Binding(get: { fields.contains(field) }, set: { on in
                                    if on { fields.insert(field) } else { fields.remove(field) }
                                }))
                                .toggleStyle(SWCheckboxStyle())
                                .swFont(.control)
                                Text(field.value(book.metadata).isEmpty ? "—" : field.value(book.metadata))
                                    .swFont(.caption).foregroundStyle(Palette.ink2).lineLimit(4)
                                    .frame(maxWidth: 170, alignment: .leading)
                                Text(field.value(candidate.metadata))
                                    .swFont(.caption).foregroundStyle(Palette.ink).lineLimit(4)
                                    .frame(maxWidth: 190, alignment: .leading)
                            }
                            Divider().gridCellUnsizedAxes(.horizontal)
                        }
                    }
                }
            }
            .padding(Space.l)
        }
    }

    private func search(_ book: Book?) async {
        guard let book else { return }
        phase = .searching
        do {
            let found = try await OpenLibrary().lookup(book.metadata)
            candidates = found
            phase = found.isEmpty ? .failed(LookupError.notFound.errorDescription ?? "") : .results
            if let first = found.first { select(first, book: book) }
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func select(_ candidate: LookupCandidate, book: Book?) {
        chosen = candidate.id
        guard let book else { return }
        // Fill only empty fields by default; changing existing details is the person's choice.
        let differences = MetadataField.differences(current: book.metadata, candidate: candidate.metadata)
        fields = Set(differences.filter { $0.value(book.metadata).isEmpty })
        coverData = nil
        useCover = false
        guard let url = candidate.coverURL, Prefs.defaults.bool(forKey: Prefs.Key.lookupCovers) else { return }
        loadingCover = true
        Task {
            let data = try? await OpenLibrary().cover(url)
            if chosen == candidate.id {
                coverData = data
                useCover = data != nil && !book.hasCover
                loadingCover = false
            }
        }
    }

    private func apply(_ book: Book?) {
        guard let book, let candidate = candidates.first(where: { $0.id == chosen }) else { return }
        var m = book.metadata
        for f in fields { f.apply(from: candidate.metadata, to: &m) }
        if !fields.isEmpty { model.updateMetadata([book.id: m], undoManager: undoManager, actionName: "Use Open Library Details") }
        if useCover, let coverData { model.setCover(coverData, for: book.id, undoManager: undoManager) }
        model.banner = Banner(text: "Updated “\(m.title)” from Open Library.", tone: .success)
        dismiss()
    }
}

/// Shown after adding protected books: what happened and what still works.
struct ProtectedSheet: View {
    @Environment(\.dismiss) private var dismiss
    let books: [Book]

    var body: some View {
        SWSheet(title: books.count == 1 ? "This book is protected" : "\(books.count) books are protected") {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Their publishers locked them with DRM, so only the app or device they were bought for can open them. Shelfwright has added them to your library with their details, but can't open or convert them.")
                    .swFont(.cardBody).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(books.prefix(8)) { b in
                        HStack(spacing: Space.s) {
                            GlyphView(.lock, size: 12, color: Palette.accentText)
                            Text(b.title).swFont(.bookTitle).foregroundStyle(Palette.ink)
                            Text(b.protection?.explanation ?? "").swFont(.caption).foregroundStyle(Palette.ink2)
                        }
                    }
                }
                Text("You'll find them under Checks › Protected.").swFont(.caption).foregroundStyle(Palette.ink2)
            }
            .padding(Space.xl)
            .frame(width: 520, alignment: .leading)
        } footer: {
            Button("OK") { dismiss() }.buttonStyle(.swPrimary).keyboardShortcut(.defaultAction)
        }
    }
}

struct TidyReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let report = model.tidyReport
        SWSheet(title: (report?.fixes.isEmpty ?? true) ? "Nothing to tidy" : "Tidied “\(report?.title ?? "")”",
                subtitle: (report?.fixes.isEmpty ?? true) ? nil : "The original is kept until you keep the changes on its card.") {
            VStack(alignment: .leading, spacing: Space.s) {
                if let fixes = report?.fixes, !fixes.isEmpty {
                    ForEach(Array(fixes.enumerated()), id: \.offset) { _, fix in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            GlyphView(.check, size: 12, color: Palette.successText)
                            Text(fix).swFont(.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text("“\(report?.title ?? "")” has none of the faults Shelfwright fixes. The file wasn't changed.")
                        .swFont(.cardBody).foregroundStyle(Palette.ink)
                }
            }
            .padding(Space.xl)
            .frame(width: 520, alignment: .leading)
        } footer: {
            Button("OK") { dismiss() }.buttonStyle(.swPrimary).keyboardShortcut(.defaultAction)
        }
    }
}
