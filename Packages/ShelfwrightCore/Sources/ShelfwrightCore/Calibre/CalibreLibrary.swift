import Foundation

/// Reads a calibre library (its metadata.db and book folders) without changing it: the database is
/// opened read-only and immutable, so SQLite doesn't even create a journal or lock file.
public struct CalibreLibrary: Sendable {
    public struct Entry: Sendable {
        public var calibreID: Int
        public var metadata: BookMetadata
        /// Book files, best format first.
        public var files: [URL]
        public var cover: URL?
        public var added: Date?
    }

    public let folder: URL
    public let entries: [Entry]

    public enum Failure: Error, LocalizedError {
        case notACalibreLibrary
        public var errorDescription: String? { "That folder isn't a calibre library (it has no metadata.db)." }
    }

    public init(folder: URL) throws {
        self.folder = folder
        let dbURL = folder.appendingPathComponent("metadata.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { throw Failure.notACalibreLibrary }
        var components = URLComponents()
        components.scheme = "file"
        components.path = dbURL.path
        components.queryItems = [URLQueryItem(name: "mode", value: "ro"), URLQueryItem(name: "immutable", value: "1")]
        let db = try SQLite(path: components.string ?? dbURL.path, readOnly: true)

        func many(_ sql: String) -> [Int: [String]] {
            var result: [Int: [String]] = [:]
            try? db.query(sql) { row in result[row.int(0), default: []].append(row.text(1)) }
            return result
        }
        let authors = many("SELECT l.book, a.name FROM books_authors_link l JOIN authors a ON a.id = l.author ORDER BY l.id")
        let tags = many("SELECT l.book, t.name FROM books_tags_link l JOIN tags t ON t.id = l.tag")
        let series = many("SELECT l.book, s.name FROM books_series_link l JOIN series s ON s.id = l.series")
        let publishers = many("SELECT l.book, p.name FROM books_publishers_link l JOIN publishers p ON p.id = l.publisher")
        let languages = many("SELECT l.book, g.lang_code FROM books_languages_link l JOIN languages g ON g.id = l.lang_code ORDER BY l.item_order")
        let comments = many("SELECT book, text FROM comments")
        var ratings: [Int: Int] = [:]
        try? db.query("SELECT l.book, r.rating FROM books_ratings_link l JOIN ratings r ON r.id = l.rating") { row in ratings[row.int(0)] = row.int(1) }
        var identifiers: [Int: [String: String]] = [:]
        try? db.query("SELECT book, type, val FROM identifiers") { row in identifiers[row.int(0), default: [:]][row.text(1).lowercased()] = row.text(2) }
        var formats: [Int: [(String, String)]] = [:]
        try? db.query("SELECT book, format, name FROM data") { row in formats[row.int(0), default: []].append((row.text(1), row.text(2))) }

        var entries: [Entry] = []
        let isoParser = ISO8601DateFormatter()
        isoParser.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate, .withSpaceBetweenDateAndTime, .withTimeZone]
        try db.query("SELECT id, title, series_index, path, has_cover, pubdate, timestamp FROM books ORDER BY id") { row in
            let id = row.int(0)
            var m = BookMetadata()
            m.title = row.text(1)
            m.authors = (authors[id] ?? []).map { $0.replacingOccurrences(of: "|", with: ",") }
            m.tags = tags[id] ?? []
            m.series = series[id]?.first ?? ""
            if !m.series.isEmpty { m.seriesIndex = row.double(2) }
            m.publisher = publishers[id]?.first ?? ""
            m.language = (languages[id]?.first).map(Self.languageCode) ?? ""
            m.summary = HTMLText.plain(comments[id]?.first ?? "")
            m.rating = (ratings[id] ?? 0) / 2
            var ids = identifiers[id] ?? [:]
            if let isbn = ids["isbn"].flatMap(ISBN.normalize) { ids["isbn"] = isbn }
            if let amazon = ids.removeValue(forKey: "amazon") { ids["asin"] = amazon }
            m.identifiers = ids
            let pubdate = row.text(5)
            // calibre stores "0101-01-01" for an unknown date.
            if pubdate.count >= 4, !pubdate.hasPrefix("0101") { m.published = String(pubdate.prefix(10)).hasSuffix("-01-01") ? String(pubdate.prefix(4)) : String(pubdate.prefix(10)) }
            let bookFolder = folder.appendingPathComponent(row.text(3), isDirectory: true)
            let files = (formats[id] ?? []).compactMap { format, name -> URL? in
                let url = bookFolder.appendingPathComponent("\(name).\(format.lowercased())")
                return BookFormat(url: url) != nil && FileManager.default.fileExists(atPath: url.path) ? url : nil
            }.sorted { (BookFormat(url: $0) ?? .cbz) < (BookFormat(url: $1) ?? .cbz) }
            let cover = bookFolder.appendingPathComponent("cover.jpg")
            entries.append(Entry(
                calibreID: id, metadata: m.normalized(), files: files,
                cover: row.int(4) != 0 && FileManager.default.fileExists(atPath: cover.path) ? cover : nil,
                added: isoParser.date(from: row.text(6))
            ))
        }
        self.entries = entries
    }

    /// calibre stores ISO 639-2 codes ("eng"); EPUB uses BCP 47 ("en").
    static func languageCode(_ code: String) -> String {
        let map = ["eng": "en", "fra": "fr", "fre": "fr", "deu": "de", "ger": "de", "spa": "es", "ita": "it", "por": "pt",
                   "nld": "nl", "dut": "nl", "rus": "ru", "jpn": "ja", "zho": "zh", "chi": "zh", "swe": "sv", "nor": "no",
                   "dan": "da", "fin": "fi", "pol": "pl", "ces": "cs", "cze": "cs", "kor": "ko", "ara": "ar", "heb": "he",
                   "tur": "tr", "ell": "el", "gre": "el", "lat": "la", "hun": "hu", "ukr": "uk", "cat": "ca"]
        return map[code.lowercased()] ?? code
    }

    /// Imports every book: each calibre book becomes one Shelfwright book with all its formats.
    /// calibre's details and cover win over what the files say. Files are copied (or bookmarked).
    public func importAll(into store: LibraryStore, mode: ImportMode, progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }) async -> ImportResult {
        var result = ImportResult()
        for (i, entry) in entries.enumerated() {
            if Task.isCancelled { break }
            progress(ImportProgress(done: i, total: entries.count, currentName: entry.metadata.title))
            guard let first = entry.files.first else {
                result.failed.append((folder.appendingPathComponent(entry.metadata.title), "No supported files"))
                continue
            }
            do {
                let hash = try LibraryStore.sha256(fileAt: first)
                if let existing = await store.book(withHash: hash) {
                    result.duplicates.append((first, existing))
                    continue
                }
                var inspected = (try? BookInspector.inspect(first)) ?? InspectedBook(format: BookFormat(url: first) ?? .epub, metadata: entry.metadata)
                inspected.metadata = entry.metadata
                if let cover = entry.cover, let data = try? Data(contentsOf: cover) { inspected.cover = data }
                let size = (try? first.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                let bookmark = mode == .inPlace ? try? first.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) : nil
                var book = try await store.add(inspected, from: first, mode: mode, hash: hash, size: size, bookmark: bookmark)
                for other in entry.files.dropFirst() {
                    guard let format = BookFormat(url: other), book.file(format) == nil, let data = try? Data(contentsOf: other) else { continue }
                    book = try await store.addFormat(format, data: data, to: book.id)
                }
                result.added.append(book)
                if book.isProtected { result.protected.append(book) }
            } catch {
                result.failed.append((first, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
            }
        }
        progress(ImportProgress(done: entries.count, total: entries.count, currentName: ""))
        return result
    }
}
