import AppKit
import OSLog
import ShelfwrightCore
import ShelfwrightRender
import SwiftUI

let log = Logger(subsystem: "com.macloving.shelfwright", category: "app")

/// A message shown in the library window's footer strip.
struct Banner: Identifiable, Equatable {
    enum Tone { case info, success, warning }
    let id = UUID()
    var text: String
    var tone: Tone = .info
}

/// Long-running work shown in the footer: imports, conversions, sending.
struct Job: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var detail: String = ""
    var progress: Double?
}

/// A group of books on the shelf, under a typeset label.
struct ShelfGroup: Identifiable {
    var id: String
    var label: String
    var place: Place?
    var books: [Book]
}

/// The library window's state and every action on the library. Main actor; slow work runs in the
/// store (an actor) or detached tasks, with results applied back here.
@MainActor
@Observable
final class AppModel {
    // Library
    private(set) var store: LibraryStore?
    private(set) var books: [BookID: Book] = [:]
    private(set) var searchIndex = SearchIndex()
    /// Precomputed sort keys (folded, numbers padded so "Volume 10" follows "Volume 9").
    private var sortKeys: [BookID: SortKeys] = [:]

    struct SortKeys {
        let title: String
        let author: String
        let series: String
        let authorGroup: String

        init(_ b: Book) {
            title = AppModel.naturalKey(AppModel.titleSortKey(b.metadata.title))
            let first = b.metadata.authors.first
            authorGroup = first.map { AuthorName.sortKey($0).folded } ?? "~unknown"
            author = first.map { AppModel.naturalKey(AuthorName.sortKey($0).folded) } ?? "~"
            series = b.metadata.series.isEmpty ? "~" : AppModel.naturalKey(b.metadata.series.folded)
        }
    }

    /// Lowercased text with digit runs padded to 8 places, so plain comparison sorts naturally.
    nonisolated static func naturalKey(_ s: String) -> String {
        var out = ""
        var digits = ""
        for c in s {
            if c.isASCII && c.isNumber { digits.append(c); continue }
            if !digits.isEmpty { out += String(repeating: "0", count: max(0, 8 - digits.count)) + digits; digits = "" }
            out.append(c)
        }
        if !digits.isEmpty { out += String(repeating: "0", count: max(0, 8 - digits.count)) + digits }
        return out
    }
    private(set) var collections: [BookCollection] = []
    private(set) var savedSearches: [SavedSearch] = []
    private(set) var loadError: String?
    private(set) var isLoaded = false
    private(set) var libraryFolder: URL?
    private(set) var isFixtureLibrary = false

    // Browsing
    var place: Place = .all { didSet { if place != oldValue { selection = []; refresh() } } }
    var searchText = "" { didSet { scheduleRefresh() } }
    var viewMode: ViewMode = ViewMode(rawValue: Prefs.defaults.string(forKey: Prefs.Key.viewMode) ?? "") ?? .shelf {
        didSet { Prefs.defaults.set(viewMode.rawValue, forKey: Prefs.Key.viewMode) }
    }
    var shelfStyle: ShelfStyle = ShelfStyle(rawValue: Prefs.defaults.string(forKey: Prefs.Key.shelfStyle) ?? "") ?? .spines {
        didSet { Prefs.defaults.set(shelfStyle.rawValue, forKey: Prefs.Key.shelfStyle) }
    }
    var grouping: Grouping = Grouping(rawValue: Prefs.defaults.string(forKey: Prefs.Key.grouping) ?? "") ?? .author {
        didSet { Prefs.defaults.set(grouping.rawValue, forKey: Prefs.Key.grouping); refresh() }
    }
    var sort: SortKey = SortKey(rawValue: Prefs.defaults.string(forKey: Prefs.Key.sort) ?? "") ?? .author {
        didSet { Prefs.defaults.set(sort.rawValue, forKey: Prefs.Key.sort); refresh() }
    }
    var sortAscending: Bool = Prefs.defaults.object(forKey: Prefs.Key.sortAscending) as? Bool ?? true {
        didSet { Prefs.defaults.set(sortAscending, forKey: Prefs.Key.sortAscending); refresh() }
    }
    var showCard: Bool = Prefs.defaults.bool(forKey: Prefs.Key.showCard) { didSet { Prefs.defaults.set(showCard, forKey: Prefs.Key.showCard) } }
    var showSidebar: Bool = Prefs.defaults.bool(forKey: Prefs.Key.showSidebar) { didSet { Prefs.defaults.set(showSidebar, forKey: Prefs.Key.showSidebar) } }
    var textSize: TextSize = TextSize(rawValue: Prefs.defaults.integer(forKey: Prefs.Key.textSize)) ?? .standard {
        didSet { Prefs.defaults.set(textSize.rawValue, forKey: Prefs.Key.textSize) }
    }
    var selection: Set<BookID> = [] {
        didSet { if selection != oldValue { isEditingCard = false; batchEditing = false } }
    }
    /// The book the keyboard last moved to (anchor for arrow keys and shift-selection).
    var focusedBook: BookID?
    var isEditingCard = false
    var searchFocusRequest = 0

    // Derived
    private(set) var visible: [Book] = []
    private(set) var groups: [ShelfGroup] = []
    private(set) var duplicateGroups: [DuplicateFinder.Group] = []
    private(set) var indexEntries: [(name: String, count: Int)] = []

    // Activity
    var jobs: [Job] = []
    var banner: Banner?
    var protectedNotice: [Book] = []
    var lookupBook: BookID?
    var batchEditing = false
    var tidyReport: (title: String, fixes: [String])?
    var alert: AlertContent?
    var importTask: Task<Void, Never>?

    let devices = DeviceMonitor()
    private var watcher: FolderWatcher?
    private var refreshTask: Task<Void, Never>?

    var importMode: ImportMode {
        get { ImportMode(rawValue: Prefs.defaults.string(forKey: Prefs.Key.importMode) ?? "") ?? .copy }
        set { Prefs.defaults.set(newValue.rawValue, forKey: Prefs.Key.importMode) }
    }

    // MARK: Start

    private(set) var profile: String?

    /// `profile` names a separate Debug library ("Shelfwright Fixtures", "Shelfwright Journeys");
    /// nil is the person's real library.
    func bootstrap(fixtures: Bool = false, profile: String? = nil) async {
        guard store == nil else { return }
        isFixtureLibrary = fixtures || profile != nil
        self.profile = profile ?? (fixtures ? "Shelfwright Fixtures" : nil)
        do {
            let locations = try Self.locations(profile: self.profile)
            libraryFolder = locations.libraryFolder
            let store = try await Task.detached { try LibraryStore(locations: locations) }.value
            self.store = store
            CoverCache.shared.configure(locations)
            await reload()
            isLoaded = true
            devices.start()
            startWatching()
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            isLoaded = true
        }
    }

    static func supportFolder(profile: String?) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(profile ?? "Shelfwright", isDirectory: true)
    }

    static func locations(profile: String?) throws -> LibraryLocations {
        let support = supportFolder(profile: profile)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(profile ?? "Shelfwright", isDirectory: true)
        var library = support.appendingPathComponent("Books", isDirectory: true)
        if profile == nil, let chosen = FolderBookmark.resolve(key: Prefs.Key.libraryBookmark) { library = chosen }
        return LibraryLocations(libraryFolder: library, supportFolder: support, cacheFolder: caches)
    }

    /// Whether the library folder is Shelfwright's own (inside its container) rather than one the person chose.
    var usesDefaultLibraryFolder: Bool { Prefs.defaults.data(forKey: Prefs.Key.libraryBookmark) == nil || isFixtureLibrary }

    func reload() async {
        guard let store else { return }
        let all = await store.allBooks()
        books = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        searchIndex = SearchIndex(all)
        sortKeys = Dictionary(uniqueKeysWithValues: all.map { ($0.id, SortKeys($0)) })
        collections = await store.collections()
        savedSearches = await store.savedSearches()
        refresh()
    }

    // MARK: Derived lists

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func refresh() {
        var ids: [BookID]
        switch place {
        case .all, .authors, .series, .tags: ids = Array(books.keys)
        case .reading: ids = books.values.filter { ($0.progress ?? 0) > 0 && ($0.progress ?? 0) < 0.98 }.map(\.id)
        case .recent:
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            ids = books.values.filter { $0.addedAt >= cutoff }.map(\.id)
        case .author(let name): ids = books.values.filter { $0.metadata.authors.contains(name) }.map(\.id)
        case .seriesNamed(let name): ids = books.values.filter { $0.metadata.series == name }.map(\.id)
        case .tag(let name): ids = books.values.filter { $0.metadata.tags.contains(name) }.map(\.id)
        case .collection(let id): ids = collections.first { $0.id == id }?.bookIDs.filter { books[$0] != nil } ?? []
        case .saved(let id):
            let query = SearchQuery(savedSearches.first { $0.id == id }?.query ?? "")
            ids = Array(searchIndex.search(query))
        case .duplicates:
            duplicateGroups = DuplicateFinder.find(Array(books.values))
            ids = duplicateGroups.flatMap(\.bookIDs)
        case .missingCovers: ids = books.values.filter { !$0.hasCover }.map(\.id)
        case .missingDetails: ids = books.values.filter { !$0.metadata.missingFields.isEmpty }.map(\.id)
        case .protected: ids = books.values.filter(\.isProtected).map(\.id)
        case .device: ids = []
        }
        let query = SearchQuery(searchText)
        if !query.isEmpty { ids = Array(searchIndex.search(query, in: ids)) }
        var list = ids.compactMap { books[$0] }
        list.sort(by: comparator())
        if place == .recent && sort == .author { list.sort { $0.addedAt > $1.addedAt } }
        visible = list
        groups = makeGroups(list)
        if place.isIndex { indexEntries = makeIndex() }
        selection = selection.filter { books[$0] != nil }
    }

    private func comparator() -> (Book, Book) -> Bool {
        let ascending = sort == .added || sort == .rating || sort == .lastRead ? sortAscending : sortAscending
        let keys = sortKeys
        let key = sort
        let empty = SortKeys(Book(id: -1, uuid: "", metadata: BookMetadata(), files: [], hasCover: false, addedAt: .distantPast, modifiedAt: .distantPast))
        return { a, b in
            let ka = keys[a.id] ?? empty, kb = keys[b.id] ?? empty
            let result: Bool
            switch key {
            case .title:
                result = ka.title < kb.title
            case .author:
                if ka.author != kb.author { result = ka.author < kb.author }
                else if ka.series != kb.series { result = ka.series < kb.series }
                else if (a.metadata.seriesIndex ?? 0) != (b.metadata.seriesIndex ?? 0) { result = (a.metadata.seriesIndex ?? 0) < (b.metadata.seriesIndex ?? 0) }
                else { result = ka.title < kb.title }
            case .series:
                if ka.series != kb.series { result = ka.series < kb.series }
                else { result = (a.metadata.seriesIndex ?? .infinity) < (b.metadata.seriesIndex ?? .infinity) }
            case .added: result = a.addedAt > b.addedAt
            case .published: result = (a.metadata.published.isEmpty ? "9999" : a.metadata.published) < (b.metadata.published.isEmpty ? "9999" : b.metadata.published)
            case .rating: result = a.metadata.rating > b.metadata.rating
            case .lastRead: result = (a.lastOpened ?? .distantPast) > (b.lastOpened ?? .distantPast)
            }
            return ascending ? result : !result
        }
    }

    nonisolated static func titleSortKey(_ title: String) -> String {
        let lower = title.folded
        for article in ["the ", "a ", "an "] where lower.hasPrefix(article) { return String(lower.dropFirst(article.count)) }
        return lower
    }

    private func makeGroups(_ list: [Book]) -> [ShelfGroup] {
        if place == .duplicates {
            return duplicateGroups.enumerated().map { i, g in
                let reason: String
                switch g.reason {
                case .identicalFile: reason = "Identical files"
                case .sameISBN: reason = "Same ISBN"
                case .sameTitleAndAuthor: reason = "Same title and author"
                }
                let first = books[g.bookIDs[0]]
                return ShelfGroup(id: "dup\(i)", label: "\(first?.title ?? "") · \(reason)", place: nil, books: g.bookIDs.compactMap { books[$0] })
            }
        }
        var order: [String] = []
        var buckets: [String: [Book]] = [:]
        var labels: [String: (String, Place?)] = [:]
        let effective: Grouping = {
            if case .author = place { return grouping == .author ? .series : grouping }
            if case .seriesNamed = place { return .none }
            return grouping
        }()
        for book in list {
            let key: String
            switch effective {
            case .author:
                let author = book.metadata.authors.first ?? ""
                key = sortKeys[book.id]?.authorGroup ?? "~unknown"
                if labels[key] == nil {
                    labels[key] = (author.isEmpty ? "Unknown author" : AuthorName.sortKey(author), author.isEmpty ? nil : .author(author))
                }
            case .series:
                key = book.metadata.series.isEmpty ? "~none" : (sortKeys[book.id]?.series ?? book.metadata.series.folded)
                if labels[key] == nil {
                    labels[key] = (book.metadata.series.isEmpty ? "Not in a series" : book.metadata.series, book.metadata.series.isEmpty ? nil : .seriesNamed(book.metadata.series))
                }
            case .none:
                let first = (sortKeys[book.id]?.title.first).map { String($0).uppercased() } ?? "#"
                key = first.rangeOfCharacter(from: .letters) == nil ? "#" : first
                labels[key] = (key, nil)
            }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(book)
        }
        if effective == .series || effective == .none {
            order.sort { a, b in
                if a.hasPrefix("~") != b.hasPrefix("~") { return !a.hasPrefix("~") }
                return a < b
            }
        }
        return order.map { key in
            ShelfGroup(id: key, label: labels[key]?.0 ?? key, place: labels[key]?.1, books: buckets[key] ?? [])
        }
    }

    private func makeIndex() -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        let query = SearchQuery(searchText)
        for book in books.values {
            switch place {
            case .authors: for a in book.metadata.authors { counts[a, default: 0] += 1 }
            case .series: if !book.metadata.series.isEmpty { counts[book.metadata.series, default: 0] += 1 }
            case .tags: for t in book.metadata.tags { counts[t, default: 0] += 1 }
            default: break
            }
        }
        var entries = counts.map { (name: $0.key, count: $0.value) }
        if !query.isEmpty {
            let needle = searchText.folded
            entries = entries.filter { $0.name.folded.contains(needle) }
        }
        let key: (String) -> String = place == .authors ? { AuthorName.sortKey($0).folded } : { Self.titleSortKey($0) }
        return entries.sorted { key($0.name).localizedStandardCompare(key($1.name)) == .orderedAscending }
    }

    var placeTitle: String {
        switch place {
        case .collection(let id): collections.first { $0.id == id }?.name ?? "Collection"
        case .saved(let id): savedSearches.first { $0.id == id }?.name ?? "Saved Search"
        case .device(let id): devices.readers.first { $0.id == id }?.name ?? "E-reader"
        default: place.title
        }
    }

    var selectedBooks: [Book] { selection.compactMap { books[$0] }.sorted(by: comparator()) }

    /// Counts for the sidebar.
    func count(for place: Place) -> Int? {
        switch place {
        case .all: books.count
        case .reading: books.values.filter { ($0.progress ?? 0) > 0 && ($0.progress ?? 0) < 0.98 }.count
        case .missingCovers: books.values.filter { !$0.hasCover }.count
        case .missingDetails: books.values.filter { !$0.metadata.missingFields.isEmpty }.count
        case .protected: books.values.filter(\.isProtected).count
        case .collection(let id): collections.first { $0.id == id }?.bookIDs.count
        default: nil
        }
    }

    // MARK: Adding books

    func addBooks(_ urls: [URL], mode: ImportMode? = nil) {
        guard let store else { return }
        let mode = mode ?? importMode
        // Keep access to dropped or chosen files for the whole import.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        let jobID = startJob("Adding books", detail: "Looking for books…")
        importTask = Task {
            let result = await Importer(store: store, mode: mode).run(urls) { progress in
                Task { @MainActor in
                    self.updateJob(jobID, detail: progress.total == 0 ? "" : "\(progress.done) of \(progress.total)",
                                   progress: progress.total == 0 ? nil : Double(progress.done) / Double(progress.total))
                }
            }
            for url in scoped { url.stopAccessingSecurityScopedResource() }
            finishJob(jobID)
            await reload()
            report(result)
            if let first = result.added.first { selection = [first.id]; focusedBook = first.id }
        }
    }

    func importCalibre(_ folder: URL) {
        guard let store else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        let library: CalibreLibrary
        do {
            library = try CalibreLibrary(folder: folder)
        } catch {
            if scoped { folder.stopAccessingSecurityScopedResource() }
            alert = AlertContent(title: "This isn't a calibre library", message: (error as? LocalizedError)?.errorDescription ?? "")
            return
        }
        let mode = importMode
        let jobID = startJob("Importing from calibre", detail: "\(library.entries.count) books")
        importTask = Task {
            let result = await library.importAll(into: store, mode: mode) { progress in
                Task { @MainActor in
                    self.updateJob(jobID, detail: "\(progress.done) of \(progress.total)", progress: Double(progress.done) / Double(max(1, progress.total)))
                }
            }
            if scoped { folder.stopAccessingSecurityScopedResource() }
            finishJob(jobID)
            await reload()
            report(result, source: "calibre")
        }
    }

    private func report(_ result: ImportResult, source: String? = nil) {
        var parts: [String] = []
        let added = result.added.count
        parts.append(added == 1 ? "Added 1 book" : "Added \(added) books")
        if let source { parts[0] += " from \(source)" }
        if !result.duplicates.isEmpty {
            parts.append(result.duplicates.count == 1 ? "1 was already in the library" : "\(result.duplicates.count) were already in the library")
        }
        if !result.failed.isEmpty {
            parts.append(result.failed.count == 1 ? "1 couldn't be read" : "\(result.failed.count) couldn't be read")
        }
        banner = Banner(text: parts.joined(separator: ". ") + ".", tone: result.failed.isEmpty ? .success : .warning)
        if !result.protected.isEmpty { protectedNotice = result.protected }
        if !result.failed.isEmpty {
            let names = result.failed.prefix(6).map { "\($0.url.lastPathComponent): \($0.reason)" }.joined(separator: "\n")
            alert = AlertContent(title: result.failed.count == 1 ? "A file couldn't be added" : "\(result.failed.count) files couldn't be added",
                                 message: names + (result.failed.count > 6 ? "\n…and \(result.failed.count - 6) more." : ""))
        }
        if result.added.isEmpty && result.failed.isEmpty && result.duplicates.isEmpty {
            banner = Banner(text: result.skippedUnsupported > 0 ? "No EPUB, PDF, MOBI, AZW3 or CBZ files there." : "Nothing to add.", tone: .info)
        }
    }

    // MARK: Editing

    func updateMetadata(_ changes: [BookID: BookMetadata], undoManager: UndoManager?, actionName: String = "Edit Details") {
        guard let store, !changes.isEmpty else { return }
        let before = changes.keys.reduce(into: [BookID: BookMetadata]()) { $0[$1] = books[$1]?.metadata }
        Task {
            do {
                let updated = try await store.update(changes)
                apply(updated)
                undoManager?.registerUndo(withTarget: self) { model in
                    MainActor.assumeIsolated { model.updateMetadata(before, undoManager: undoManager, actionName: actionName) }
                }
                undoManager?.setActionName(actionName)
            } catch {
                show(error, title: "The details couldn't be saved")
            }
        }
    }

    func setCover(_ data: Data?, for id: BookID, undoManager: UndoManager?) {
        guard let store, let book = books[id] else { return }
        let previous = book.hasCover ? try? Data(contentsOf: store.locations.coverURL(book.uuid)) : nil
        Task {
            do {
                CoverCache.shared.invalidate(book)
                let updated = try await store.setCover(data, for: id)
                apply([updated])
                undoManager?.registerUndo(withTarget: self) { model in
                    MainActor.assumeIsolated { model.setCover(previous, for: id, undoManager: undoManager) }
                }
                undoManager?.setActionName(data == nil ? "Remove Cover" : "Change Cover")
            } catch {
                show(error, title: "The cover couldn't be changed")
            }
        }
    }

    func apply(_ updated: [Book]) {
        for book in updated {
            books[book.id] = book
            searchIndex.update(book)
            sortKeys[book.id] = SortKeys(book)
        }
        refresh()
    }

    func removeBooks(_ ids: [BookID]) {
        guard let store else { return }
        Task {
            do {
                try await store.remove(ids)
                for id in ids { books[id] = nil; searchIndex.remove(id); sortKeys[id] = nil }
                selection.subtract(ids)
                collections = await store.collections()
                refresh()
                banner = Banner(text: ids.count == 1 ? "Removed 1 book. Its file is in the Trash." : "Removed \(ids.count) books. Their files are in the Trash.")
            } catch {
                show(error, title: "The books couldn't be removed")
            }
        }
    }

    /// Writes details into EPUB files, keeping originals until confirmed.
    func writeDetails(_ ids: [BookID]) {
        guard let store else { return }
        let epubs = ids.compactMap { books[$0] }.filter { $0.file(.epub) != nil && !$0.isProtected }
        let skipped = ids.count - epubs.count
        guard !epubs.isEmpty else {
            alert = AlertContent(title: "Nothing to write", message: "Details can be written into EPUB files only, and never into protected books.")
            return
        }
        let jobID = startJob("Writing details into files", detail: "0 of \(epubs.count)")
        Task {
            var updated: [Book] = []
            var failures: [String] = []
            for (i, book) in epubs.enumerated() {
                do { updated.append(try await store.writeDetailsToEPUB(book.id)) } catch {
                    failures.append("\(book.title): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
                }
                updateJob(jobID, detail: "\(i + 1) of \(epubs.count)", progress: Double(i + 1) / Double(epubs.count))
            }
            finishJob(jobID)
            apply(updated)
            var text = updated.count == 1 ? "Wrote details into 1 file. The original is kept until you keep the changes." : "Wrote details into \(updated.count) files. The originals are kept until you keep the changes."
            if skipped > 0 { text += " \(skipped) weren't EPUB files." }
            banner = Banner(text: text, tone: failures.isEmpty ? .success : .warning)
            if !failures.isEmpty { alert = AlertContent(title: "Some files couldn't be written", message: failures.prefix(6).joined(separator: "\n")) }
        }
    }

    func keepWrittenChanges(_ ids: [BookID]) {
        guard let store else { return }
        Task {
            var updated: [Book] = []
            for id in ids where books[id]?.hasPendingOriginal == true {
                if let book = try? await store.confirmWrittenDetails(id) { updated.append(book) }
            }
            apply(updated)
            banner = Banner(text: updated.count == 1 ? "Kept the changes. The original copy is deleted." : "Kept the changes in \(updated.count) files. The original copies are deleted.", tone: .success)
        }
    }

    func restoreOriginals(_ ids: [BookID]) {
        guard let store else { return }
        Task {
            var updated: [Book] = []
            for id in ids where books[id]?.hasPendingOriginal == true {
                do { updated.append(try await store.restoreOriginal(id)) } catch { show(error, title: "The original couldn't be restored") }
            }
            apply(updated)
            banner = Banner(text: updated.count == 1 ? "Restored the original file." : "Restored \(updated.count) original files.")
        }
    }

    // MARK: Conversion

    func convert(_ id: BookID, to target: BookFormat) {
        guard let store, let book = books[id] else { return }
        if book.isProtected { explainProtection(book); return }
        let source: BookFormat? = switch target {
        case .epub: book.file(.azw3) != nil ? .azw3 : (book.file(.mobi) != nil ? .mobi : nil)
        case .pdf: book.file(.epub) != nil ? .epub : (book.file(.cbz) != nil ? .cbz : nil)
        case .mobi: book.file(.epub) != nil ? .epub : nil
        default: nil
        }
        guard let source, let file = book.file(source) else { return }
        let jobID = startJob("Converting \(book.title)", detail: "\(source.displayName) to \(target.displayName)")
        let url = store.url(for: file)
        let cover = book.hasCover ? try? Data(contentsOf: store.locations.coverURL(book.uuid)) : nil
        let metadata = book.metadata
        Task {
            let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let start = Date()
            do {
                let data: Data
                if source == .epub && target == .pdf {
                    data = try await EPUBToPDF.pdf(from: url, metadata: metadata, cover: cover) { p in
                        self.updateJob(jobID, detail: "EPUB to PDF", progress: p)
                    }
                } else {
                    data = try await Task.detached { try Converter.convert(url, from: source, to: target, metadata: metadata, cover: cover) }.value
                }
                let updated = try await store.addFormat(target, data: data, to: id)
                apply([updated])
                finishJob(jobID)
                log.info("Converted \(source.rawValue, privacy: .public) to \(target.rawValue, privacy: .public) in \(Date().timeIntervalSince(start), privacy: .public) s")
                banner = Banner(text: "Converted “\(book.title)” to \(target.displayName). It's another format of the same book.", tone: .success)
            } catch {
                finishJob(jobID)
                show(error, title: "“\(book.title)” couldn't be converted")
            }
        }
    }

    func tidy(_ id: BookID) {
        guard let store, let book = books[id], let file = book.file(.epub) else { return }
        if book.isProtected { explainProtection(book); return }
        let url = store.url(for: file)
        let jobID = startJob("Tidying \(book.title)")
        Task {
            let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let (data, report) = try await Task.detached { try EPUBTidy.tidy(Data(contentsOf: url)) }.value
                finishJob(jobID)
                if report.isClean {
                    tidyReport = (book.title, [])
                    return
                }
                let updated = try await store.replaceEPUBKeepingOriginal(id, with: data)
                apply([updated])
                tidyReport = (book.title, report.fixes)
            } catch {
                finishJob(jobID)
                show(error, title: "“\(book.title)” couldn't be tidied")
            }
        }
    }

    // MARK: Sending

    func send(_ ids: [BookID], to device: ReaderDevice) {
        guard let store else { return }
        let list = ids.compactMap { books[$0] }
        let jobID = startJob("Sending to \(device.name)", detail: "0 of \(list.count)")
        Task {
            var sent = 0
            var problems: [String] = []
            for (i, book) in list.enumerated() {
                let plan = SendPlan.make(for: book, device: device)
                do {
                    switch plan.step {
                    case .copy(let format):
                        guard let file = book.file(format) else { continue }
                        let url = store.url(for: file)
                        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
                        _ = try await Task.detached { try DeviceSender.copy(url, named: plan.fileName, to: device) }.value
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        sent += 1
                    case .convert(let from, let to):
                        guard let file = book.file(from) else { continue }
                        let url = store.url(for: file)
                        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
                        let cover = book.hasCover ? try? Data(contentsOf: store.locations.coverURL(book.uuid)) : nil
                        let metadata = book.metadata
                        let data: Data
                        if from == .epub && to == .pdf {
                            data = try await EPUBToPDF.pdf(from: url, metadata: metadata, cover: cover)
                        } else {
                            data = try await Task.detached { try Converter.convert(url, from: from, to: to, metadata: metadata, cover: cover) }.value
                        }
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        _ = try await Task.detached { try DeviceSender.write(data, named: plan.fileName, to: device) }.value
                        sent += 1
                    case .unsupported(let why):
                        problems.append(why)
                    }
                } catch {
                    problems.append("“\(book.title)”: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
                }
                updateJob(jobID, detail: "\(i + 1) of \(list.count)", progress: Double(i + 1) / Double(list.count))
            }
            finishJob(jobID)
            banner = Banner(text: sent == 1 ? "Sent 1 book to \(device.name)." : "Sent \(sent) books to \(device.name).", tone: problems.isEmpty ? .success : .warning)
            if !problems.isEmpty {
                alert = AlertContent(title: problems.count == 1 ? "A book wasn't sent" : "\(problems.count) books weren't sent", message: problems.prefix(6).joined(separator: "\n"))
            }
        }
    }

    // MARK: Collections and saved searches

    func createCollection(named name: String, with ids: [BookID] = []) {
        guard let store else { return }
        Task {
            if let c = try? await store.createCollection(name, bookIDs: ids) {
                collections = await store.collections()
                place = .collection(c.id)
            }
        }
    }

    func addToCollection(_ id: Int64, _ ids: [BookID]) {
        guard let store else { return }
        Task {
            try? await store.addToCollection(id, books: ids)
            collections = await store.collections()
            refresh()
            let name = collections.first { $0.id == id }?.name ?? "the collection"
            banner = Banner(text: ids.count == 1 ? "Added 1 book to \(name)." : "Added \(ids.count) books to \(name).")
        }
    }

    func removeFromCollection(_ id: Int64, _ ids: [BookID]) {
        guard let store else { return }
        Task {
            try? await store.removeFromCollection(id, books: ids)
            collections = await store.collections()
            refresh()
        }
    }

    func renameCollection(_ id: Int64, to name: String) {
        guard let store else { return }
        Task { try? await store.renameCollection(id, to: name); collections = await store.collections() }
    }

    func deleteCollection(_ id: Int64) {
        guard let store else { return }
        Task {
            try? await store.deleteCollection(id)
            collections = await store.collections()
            if place == .collection(id) { place = .all }
        }
    }

    func saveSearch(named name: String, query: String) {
        guard let store else { return }
        Task {
            if let s = try? await store.saveSearch(name: name, query: query) {
                savedSearches = await store.savedSearches()
                searchText = ""
                place = .saved(s.id)
            }
        }
    }

    func deleteSavedSearch(_ id: Int64) {
        guard let store else { return }
        Task {
            try? await store.deleteSavedSearch(id)
            savedSearches = await store.savedSearches()
            if place == .saved(id) { place = .all }
        }
    }

    // MARK: Library folder and watching

    /// Moves the library to a folder the person chose: copies every book there, then switches.
    func moveLibrary(to folder: URL) {
        guard let store else { return }
        _ = folder.startAccessingSecurityScopedResource()
        let old = store.locations.libraryFolder
        let jobID = startJob("Moving the library", detail: folder.lastPathComponent)
        Task {
            do {
                try await Task.detached {
                    let fm = FileManager.default
                    let enumerator = fm.enumerator(at: old, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                    while let url = enumerator?.nextObject() as? URL {
                        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                        let relative = String(url.path.dropFirst(old.path.count + 1))
                        let target = folder.appendingPathComponent(relative)
                        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: url, to: target) }
                    }
                }.value
                FolderBookmark.save(folder, key: Prefs.Key.libraryBookmark)
                self.store = nil
                finishJob(jobID)
                await bootstrap(fixtures: isFixtureLibrary, profile: profile)
                banner = Banner(text: "The library is now in “\(folder.lastPathComponent)”. The old copies are still in the previous folder.", tone: .success)
            } catch {
                finishJob(jobID)
                show(error, title: "The library couldn't be moved")
            }
        }
    }

    var watchedFolder: URL? {
        Prefs.defaults.data(forKey: Prefs.Key.watchBookmark) == nil ? nil : FolderBookmark.resolve(key: Prefs.Key.watchBookmark)
    }

    func startWatching() {
        watcher?.stop()
        watcher = nil
        guard Prefs.defaults.bool(forKey: Prefs.Key.watchEnabled), let folder = watchedFolder else { return }
        let watcher = FolderWatcher { [weak self] urls in
            Task { @MainActor in self?.addBooks(urls) }
        }
        watcher.start(folder)
        self.watcher = watcher
    }

    func setWatchedFolder(_ url: URL?) {
        if let url { FolderBookmark.save(url, key: Prefs.Key.watchBookmark) } else { FolderBookmark.clear(key: Prefs.Key.watchBookmark) }
        Prefs.defaults.set(url != nil, forKey: Prefs.Key.watchEnabled)
        startWatching()
        // Add what's already there once.
        if let url { addBooks([url]) }
    }

    // MARK: Files

    func fileURL(_ book: Book, format: BookFormat? = nil) -> URL? {
        guard let store, let file = format.flatMap(book.file) ?? book.primaryFile else { return nil }
        return store.url(for: file)
    }

    func revealInFinder(_ book: Book) {
        guard let file = book.primaryFile, let url = fileURL(book) else { return }
        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            alert = AlertContent(title: "The file can't be found", message: "“\(url.lastPathComponent)” may have been moved or deleted.")
        }
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    func explainProtection(_ book: Book) {
        alert = AlertContent(
            title: "“\(book.title)” is protected",
            message: "\(book.protection?.explanation ?? "") Shelfwright keeps it in your library with its details, but can't open or convert protected books. You can still read it in the app or on the device it was bought for."
        )
    }

    // MARK: Jobs and messages

    func startJob(_ title: String, detail: String = "") -> UUID {
        let job = Job(title: title, detail: detail)
        jobs.append(job)
        return job.id
    }

    func updateJob(_ id: UUID, detail: String? = nil, progress: Double? = nil) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        if let detail { jobs[i].detail = detail }
        if let progress { jobs[i].progress = progress }
    }

    func finishJob(_ id: UUID) { jobs.removeAll { $0.id == id } }

    func show(_ error: Error, title: String) {
        // Never log titles, paths or contents: only the kind of error.
        log.error("Operation failed: \(String(describing: type(of: error)), privacy: .public)")
        alert = AlertContent(title: title, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }
}

struct AlertContent: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
}
