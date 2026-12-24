import CryptoKit
import Foundation

public enum LibraryError: Error, LocalizedError, Equatable {
    case notFound
    case fileMissing(String)
    case notEPUB
    case noOriginal
    case hasOwnFile(BookFormat)
    case differentFileInTheWay(String)

    public var errorDescription: String? {
        switch self {
        case .notFound: "The book is no longer in the library."
        case .fileMissing(let name): "The file \(name) can't be found. It may have been moved or deleted."
        case .notEPUB: "Details can only be written into EPUB files."
        case .noOriginal: "There's no kept original for this book."
        case .hasOwnFile(let format): "The book already has its own \(format.displayName) file outside the library folder. Remove that format first."
        case .differentFileInTheWay(let name): "The folder already has a different file at \(name). Choose an empty folder."
        }
    }
}

/// Folders the library uses. The library folder holds the books; the support folder holds the
/// database, covers and kept originals; the cache folder holds thumbnails and conversions.
public struct LibraryLocations: Sendable {
    public var libraryFolder: URL
    public var supportFolder: URL
    public var cacheFolder: URL

    public init(libraryFolder: URL, supportFolder: URL, cacheFolder: URL) {
        self.libraryFolder = libraryFolder
        self.supportFolder = supportFolder
        self.cacheFolder = cacheFolder
    }

    public var database: URL { supportFolder.appendingPathComponent("Library.sqlite") }
    public var covers: URL { supportFolder.appendingPathComponent("Covers", isDirectory: true) }
    public var originals: URL { supportFolder.appendingPathComponent("Originals", isDirectory: true) }
    public var thumbnails: URL { cacheFolder.appendingPathComponent("Thumbnails", isDirectory: true) }
    public var conversions: URL { cacheFolder.appendingPathComponent("Conversions", isDirectory: true) }

    public func coverURL(_ uuid: String) -> URL { covers.appendingPathComponent("\(uuid).jpg") }
}

/// The library database and files. One actor owns the SQLite connection; every write is a transaction.
public actor LibraryStore {
    public nonisolated let locations: LibraryLocations
    private let db: SQLite
    private var books: [BookID: Book] = [:]
    private var hashes: [String: BookID] = [:]
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()
    private let decoder = JSONDecoder()
    private let trash: @Sendable (URL) throws -> Void

    public static let schemaVersion = 1

    /// `trash` is for tests, which must not fill the person's Trash.
    public init(locations: LibraryLocations, trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        self.locations = locations
        self.trash = trash
        let fm = FileManager.default
        for folder in [locations.supportFolder, locations.covers, locations.originals, locations.thumbnails, locations.conversions, locations.libraryFolder] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        db = try SQLite(path: locations.database.path)
        try Self.migrate(db)
        (books, hashes) = try Self.loadAll(db)
    }

    static func migrate(_ db: SQLite) throws {
        let version = db.userVersion
        if version > schemaVersion { throw SQLiteError.newerSchema(version) }
        if version < 1 {
            try db.transaction {
                try db.execute("""
                CREATE TABLE IF NOT EXISTS books(
                  id INTEGER PRIMARY KEY AUTOINCREMENT, uuid TEXT UNIQUE NOT NULL, metadata TEXT NOT NULL,
                  has_cover INTEGER NOT NULL DEFAULT 0, spine_color INTEGER, added REAL NOT NULL, modified REAL NOT NULL,
                  opened REAL, progress REAL, protection TEXT);
                CREATE TABLE IF NOT EXISTS files(
                  id INTEGER PRIMARY KEY, book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
                  format TEXT NOT NULL, path TEXT NOT NULL, managed INTEGER NOT NULL, bookmark BLOB,
                  size INTEGER NOT NULL, hash TEXT NOT NULL, added REAL NOT NULL, backup TEXT);
                CREATE INDEX IF NOT EXISTS files_hash ON files(hash);
                CREATE INDEX IF NOT EXISTS files_book ON files(book_id);
                CREATE TABLE IF NOT EXISTS collections(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS collection_books(
                  collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                  book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
                  position INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(collection_id, book_id));
                CREATE TABLE IF NOT EXISTS saved_searches(id INTEGER PRIMARY KEY, name TEXT NOT NULL, query TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS reading(book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE, location TEXT NOT NULL, updated REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS annotations(
                  id INTEGER PRIMARY KEY, book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
                  kind TEXT NOT NULL, spine INTEGER NOT NULL, start INTEGER NOT NULL, end INTEGER NOT NULL,
                  text TEXT NOT NULL, note TEXT NOT NULL, color TEXT NOT NULL, created REAL NOT NULL, page INTEGER);
                CREATE INDEX IF NOT EXISTS annotations_book ON annotations(book_id);
                PRAGMA user_version = 1;
                """)
            }
        }
    }

    private static func loadAll(_ db: SQLite) throws -> ([BookID: Book], [String: BookID]) {
        let decoder = JSONDecoder()
        var hashes: [String: BookID] = [:]
        var loaded: [BookID: Book] = [:]
        try db.query("SELECT id, uuid, metadata, has_cover, spine_color, added, modified, opened, progress, protection FROM books") { row in
            let id = Int64(row.int(0))
            let metadata = (try? decoder.decode(BookMetadata.self, from: Data(row.text(2).utf8))) ?? BookMetadata(title: "Untitled")
            loaded[id] = Book(
                id: id, uuid: row.text(1), metadata: metadata, files: [], hasCover: row.int(3) != 0,
                spineColor: row.optionalInt(4), addedAt: Date(timeIntervalSince1970: row.double(5)),
                modifiedAt: Date(timeIntervalSince1970: row.double(6)),
                lastOpened: row.optionalDouble(7).map(Date.init(timeIntervalSince1970:)),
                progress: row.optionalDouble(8), protection: ProtectionKind(rawValue: row.text(9))
            )
        }
        try db.query("SELECT id, book_id, format, path, managed, bookmark, size, hash, added, backup FROM files ORDER BY id") { row in
            let bookID = Int64(row.int(1))
            guard let format = BookFormat(rawValue: row.text(2)) else { return }
            let file = BookFile(
                id: Int64(row.int(0)), format: format, path: row.text(3), isManaged: row.int(4) != 0, bookmark: row.blob(5),
                size: Int64(row.int(6)), hash: row.text(7), addedAt: Date(timeIntervalSince1970: row.double(8)),
                originalBackup: row.text(9).isEmpty ? nil : row.text(9)
            )
            loaded[bookID]?.files.append(file)
            hashes[file.hash] = bookID
        }
        return (loaded, hashes)
    }

    // MARK: Reading

    public func allBooks() -> [Book] { Array(books.values) }
    public func book(_ id: BookID) -> Book? { books[id] }
    public func book(withHash hash: String) -> Book? { hashes[hash].flatMap { books[$0] } }
    public var count: Int { books.count }

    /// URL of a book file. External files are resolved from their bookmark; the caller must call
    /// `startAccessingSecurityScopedResource` on the result when `isManaged` is false.
    public nonisolated func url(for file: BookFile) -> URL {
        if file.isManaged { return locations.libraryFolder.appendingPathComponent(file.path) }
        if let bookmark = file.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        return URL(fileURLWithPath: file.path)
    }

    // MARK: Adding

    /// Adds a new book unless one with the same contents is there. Checking and adding are one step, so two copies
    /// imported at the same moment don't both get in.
    func addIfNew(_ inspected: InspectedBook, from source: URL, mode: ImportMode, hash: String, size: Int64, bookmark: Data?) throws -> (book: Book, isNew: Bool) {
        if let existing = book(withHash: hash) { return (existing, false) }
        return (try add(inspected, from: source, mode: mode, hash: hash, size: size, bookmark: bookmark), true)
    }

    /// Adds a new book from an inspected file. Returns the new book.
    public func add(_ inspected: InspectedBook, from source: URL, mode: ImportMode, hash: String, size: Int64, bookmark: Data? = nil) throws -> Book {
        let uuid = UUID().uuidString.lowercased()
        var metadata = inspected.metadata.normalized()
        if metadata.title.isEmpty { metadata.title = source.deletingPathExtension().lastPathComponent }
        let now = Date()
        var stored = false
        var spineColor: Int?
        if let cover = inspected.cover, let jpeg = ImageCodec.normalizedJPEG(cover) {
            try jpeg.write(to: locations.coverURL(uuid), options: .atomic)
            stored = true
            if let thumb = ImageCodec.thumbnail(jpeg, maxPixel: 64) {
                let c = ImageCodec.spineColor(thumb)
                spineColor = Int(c.r * 255) << 16 | Int(c.g * 255) << 8 | Int(c.b * 255)
            }
        }
        let (path, managed) = try place(source, format: inspected.format, metadata: metadata, mode: mode)
        var newBook: Book?
        do {
            try db.transaction {
                let id = try db.run("INSERT INTO books(uuid, metadata, has_cover, spine_color, added, modified, protection) VALUES(?,?,?,?,?,?,?)", [
                    .text(uuid), .text(json(metadata)), .int(stored ? 1 : 0), spineColor.map { .int(Int64($0)) } ?? .null,
                    .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970), inspected.protection.map { .text($0.rawValue) } ?? .null,
                ])
                let fileID = try db.run("INSERT INTO files(book_id, format, path, managed, bookmark, size, hash, added) VALUES(?,?,?,?,?,?,?,?)", [
                    .int(id), .text(inspected.format.rawValue), .text(path), .int(managed ? 1 : 0), bookmark.map { .blob($0) } ?? .null,
                    .int(size), .text(hash), .double(now.timeIntervalSince1970),
                ])
                let file = BookFile(id: fileID, format: inspected.format, path: path, isManaged: managed, bookmark: bookmark, size: size, hash: hash, addedAt: now)
                newBook = Book(id: id, uuid: uuid, metadata: metadata, files: [file], hasCover: stored, spineColor: spineColor,
                               addedAt: now, modifiedAt: now, protection: inspected.protection)
            }
        } catch {
            if managed { try? FileManager.default.removeItem(at: locations.libraryFolder.appendingPathComponent(path)) }
            throw error
        }
        guard let book = newBook else { throw LibraryError.notFound }
        books[book.id] = book
        hashes[hash] = book.id
        return book
    }

    /// Adds another format of an existing book (a conversion result). The data is written into the library.
    public func addFormat(_ format: BookFormat, data: Data, to id: BookID) throws -> Book {
        guard var book = books[id] else { throw LibraryError.notFound }
        let hash = Self.sha256(data)
        if let existing = book.file(format) {
            // A file the person keeps elsewhere isn't Shelfwright's to replace.
            guard existing.isManaged else { throw LibraryError.hasOwnFile(format) }
            // The older file may be the one that was added, not a conversion, so it goes to the Trash.
            let url = self.url(for: existing)
            if FileManager.default.fileExists(atPath: url.path), Self.sha256(data) != existing.hash {
                let aside = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) (replaced).\(url.pathExtension)")
                try? FileManager.default.removeItem(at: aside)
                try FileManager.default.copyItem(at: url, to: aside)
                do { try trash(aside) } catch { try? FileManager.default.removeItem(at: aside); throw error }
            }
            try data.write(to: url, options: .atomic)
            hashes[existing.hash] = nil
            try db.run("UPDATE files SET size=?, hash=? WHERE id=?", [.int(Int64(data.count)), .text(hash), .int(existing.id)])
            if let i = book.files.firstIndex(where: { $0.id == existing.id }) {
                book.files[i].size = Int64(data.count)
                book.files[i].hash = hash
            }
        } else {
            let relative = try reservePath(format: format, metadata: book.metadata, near: book.files.first(where: \.isManaged)?.path)
            let target = locations.libraryFolder.appendingPathComponent(relative)
            try data.write(to: target, options: .atomic)
            let now = Date()
            let fileID = try db.run("INSERT INTO files(book_id, format, path, managed, size, hash, added) VALUES(?,?,?,?,?,?,?)", [
                .int(id), .text(format.rawValue), .text(relative), .int(1), .int(Int64(data.count)), .text(hash), .double(now.timeIntervalSince1970),
            ])
            book.files.append(BookFile(id: fileID, format: format, path: relative, isManaged: true, size: Int64(data.count), hash: hash, addedAt: now))
        }
        hashes[hash] = id
        books[id] = book
        return book
    }

    /// Where a new file goes: copied into Author/Title/ or left in place.
    private func place(_ source: URL, format: BookFormat, metadata: BookMetadata, mode: ImportMode) throws -> (String, Bool) {
        switch mode {
        case .inPlace:
            return (source.path, false)
        case .copy:
            let relative = try reservePath(format: format, metadata: metadata, near: nil)
            let target = locations.libraryFolder.appendingPathComponent(relative)
            try FileManager.default.copyItem(at: source, to: target)
            return (relative, true)
        }
    }

    /// "Austen, Jane/Emma/Emma.epub", made unique with " (2)" and so on.
    private func reservePath(format: BookFormat, metadata: BookMetadata, near: String?) throws -> String {
        let fm = FileManager.default
        let folder: String
        if let near {
            folder = (near as NSString).deletingLastPathComponent
        } else {
            let author = metadata.authors.first.map { AuthorName.sortKey($0) } ?? "Unknown Author"
            var title = metadata.title.safeFileName
            var candidate = "\(author.safeFileName)/\(title)"
            var n = 2
            while fm.fileExists(atPath: locations.libraryFolder.appendingPathComponent(candidate).path) {
                title = "\(metadata.title.safeFileName) (\(n))"
                candidate = "\(author.safeFileName)/\(title)"
                n += 1
            }
            folder = candidate
        }
        try fm.createDirectory(at: locations.libraryFolder.appendingPathComponent(folder), withIntermediateDirectories: true)
        var name = "\(metadata.title.safeFileName).\(format.fileExtension)"
        var n = 2
        while fm.fileExists(atPath: locations.libraryFolder.appendingPathComponent(folder).appendingPathComponent(name).path) {
            name = "\(metadata.title.safeFileName) (\(n)).\(format.fileExtension)"
            n += 1
        }
        return "\(folder)/\(name)"
    }

    // MARK: Editing

    /// Saves new details for books. Managed files are renamed to match a changed author or title.
    @discardableResult
    public func update(_ changes: [BookID: BookMetadata]) throws -> [Book] {
        var updated: [Book] = []
        let now = Date()
        try db.transaction {
            for (id, metadata) in changes {
                guard var book = books[id] else { continue }
                let normalized = metadata.normalized()
                try db.run("UPDATE books SET metadata=?, modified=? WHERE id=?", [.text(json(normalized)), .double(now.timeIntervalSince1970), .int(id)])
                book.metadata = normalized
                book.modifiedAt = now
                updated.append(book)
            }
        }
        for var book in updated {
            book = (try? reorganize(book)) ?? book
            books[book.id] = book
        }
        return updated.map { books[$0.id]! }
    }

    /// Moves a book's managed files so their folder matches its current author and title.
    private func reorganize(_ book: Book) throws -> Book {
        var book = book
        let author = (book.metadata.authors.first.map { AuthorName.sortKey($0) } ?? "Unknown Author").safeFileName
        let title = book.metadata.title.safeFileName
        let fm = FileManager.default
        for (i, file) in book.files.enumerated() where file.isManaged {
            let currentFolder = (file.path as NSString).deletingLastPathComponent
            let parts = currentFolder.split(separator: "/")
            guard parts.count == 2 else { continue }
            let currentAuthor = String(parts[0]), currentTitle = String(parts[1])
            let titleMatches = currentTitle == title || currentTitle.hasPrefix(title + " (")
            if currentAuthor == author && titleMatches && (file.path as NSString).lastPathComponent.hasPrefix(title) { continue }
            var folder = "\(author)/\(title)"
            var n = 2
            while fm.fileExists(atPath: locations.libraryFolder.appendingPathComponent(folder).path), folder != currentFolder {
                // Another book's folder; use a numbered one unless it's this book's own.
                let siblings = books.values.contains { $0.id != book.id && $0.files.contains { ($0.path as NSString).deletingLastPathComponent == folder } }
                if !siblings { break }
                folder = "\(author)/\(title) (\(n))"
                n += 1
            }
            let target = "\(folder)/\(title).\(file.format.fileExtension)"
            guard target != file.path else { continue }
            let from = locations.libraryFolder.appendingPathComponent(file.path)
            let to = locations.libraryFolder.appendingPathComponent(target)
            guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: from, to: to)
            do {
                try db.run("UPDATE files SET path=? WHERE id=?", [.text(target), .int(file.id)])
            } catch {
                try? fm.moveItem(at: to, to: from)
                throw error
            }
            book.files[i].path = target
            removeIfEmpty(locations.libraryFolder.appendingPathComponent(currentFolder))
        }
        return book
    }

    private func removeIfEmpty(_ folder: URL) {
        let fm = FileManager.default
        var current = folder
        for _ in 0..<2 {
            let contents = (try? fm.contentsOfDirectory(atPath: current.path))?.filter { $0 != ".DS_Store" } ?? ["x"]
            guard contents.isEmpty, current.path.hasPrefix(locations.libraryFolder.path), current != locations.libraryFolder else { return }
            try? fm.removeItem(at: current)
            current = current.deletingLastPathComponent()
        }
    }

    public func setCover(_ data: Data?, for id: BookID) throws -> Book {
        guard var book = books[id] else { throw LibraryError.notFound }
        let url = locations.coverURL(book.uuid)
        if let data, let jpeg = ImageCodec.normalizedJPEG(data) {
            try jpeg.write(to: url, options: .atomic)
            book.hasCover = true
            if let thumb = ImageCodec.thumbnail(jpeg, maxPixel: 64) {
                let c = ImageCodec.spineColor(thumb)
                book.spineColor = Int(c.r * 255) << 16 | Int(c.g * 255) << 8 | Int(c.b * 255)
            }
        } else {
            try? FileManager.default.removeItem(at: url)
            book.hasCover = false
            book.spineColor = nil
        }
        book.modifiedAt = Date()
        try db.run("UPDATE books SET has_cover=?, spine_color=?, modified=? WHERE id=?", [
            .int(book.hasCover ? 1 : 0), book.spineColor.map { .int(Int64($0)) } ?? .null, .double(book.modifiedAt.timeIntervalSince1970), .int(id),
        ])
        clearThumbnails(book.uuid)
        books[id] = book
        return book
    }

    public nonisolated func clearThumbnails(_ uuid: String) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: locations.thumbnails.path)) ?? [] where name.hasPrefix(uuid) {
            try? fm.removeItem(at: locations.thumbnails.appendingPathComponent(name))
        }
    }

    /// Removes books from the library. Managed files go to the Trash; files left in place are untouched.
    public func remove(_ ids: [BookID], trashFiles: Bool = true) throws {
        try db.transaction {
            for id in ids { try db.run("DELETE FROM books WHERE id=?", [.int(id)]) }
        }
        for id in ids {
            guard let book = books.removeValue(forKey: id) else { continue }
            for file in book.files {
                hashes[file.hash] = nil
                if file.isManaged && trashFiles {
                    let url = locations.libraryFolder.appendingPathComponent(file.path)
                    try? trash(url)
                    removeIfEmpty(url.deletingLastPathComponent())
                }
                if let backup = file.originalBackup { trashOriginal(backup, of: book) }
            }
            try? FileManager.default.removeItem(at: locations.coverURL(book.uuid))
            clearThumbnails(book.uuid)
        }
    }

    /// The kept original is the only copy without Shelfwright's changes: it goes to the Trash under a name that says so.
    private func trashOriginal(_ backup: String, of book: Book) {
        let fm = FileManager.default
        let kept = locations.originals.appendingPathComponent(backup)
        let named = locations.originals.appendingPathComponent("\(book.title.safeFileName) (original).\((backup as NSString).pathExtension)")
        try? fm.removeItem(at: named)
        guard (try? fm.moveItem(at: kept, to: named)) != nil else { return }
        // If it can't go to the Trash it stays in the originals folder rather than being lost.
        try? trash(named)
    }

    public func removeFormat(_ fileID: Int64, from id: BookID) throws -> Book {
        guard var book = books[id], let file = book.files.first(where: { $0.id == fileID }), book.files.count > 1 else { throw LibraryError.notFound }
        try db.run("DELETE FROM files WHERE id=?", [.int(fileID)])
        if file.isManaged { try? trash(locations.libraryFolder.appendingPathComponent(file.path)) }
        if let backup = file.originalBackup { trashOriginal(backup, of: book) }
        hashes[file.hash] = nil
        book.files.removeAll { $0.id == fileID }
        books[id] = book
        return book
    }

    // MARK: Writing details into EPUB files

    /// Writes a book's details (and cover) into its EPUB. The original is kept in the originals
    /// folder until `confirmWrittenDetails` or `restoreOriginal`.
    public func writeDetailsToEPUB(_ id: BookID) throws -> Book {
        guard let book = books[id], let index = book.files.firstIndex(where: { $0.format == .epub }) else { throw LibraryError.notEPUB }
        let file = book.files[index]
        let url = self.url(for: file)
        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { throw LibraryError.fileMissing(url.lastPathComponent) }
        let epub = try EPUBBook(url: url)
        if let protection = epub.protection { throw EPUBError.protected(protection) }
        let cover = book.hasCover ? try? Data(contentsOf: locations.coverURL(book.uuid)) : nil
        let coverChanged = cover != nil && epub.coverData().flatMap { ImageCodec.normalizedJPEG($0) } != cover
        let data = try EPUBWriter.rewrite(epub, metadata: book.metadata, cover: coverChanged ? cover : nil)
        return try replaceEPUBKeepingOriginal(id, with: data)
    }

    /// Replaces a book's EPUB with new contents (written details, a tidied file), keeping the
    /// original in the originals folder until the person confirms or restores it.
    public func replaceEPUBKeepingOriginal(_ id: BookID, with data: Data) throws -> Book {
        guard var book = books[id], let index = book.files.firstIndex(where: { $0.format == .epub }) else { throw LibraryError.notEPUB }
        let file = book.files[index]
        let url = self.url(for: file)
        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if file.originalBackup == nil {
            let backupName = "\(book.uuid)-\(file.id).epub"
            let backupURL = locations.originals.appendingPathComponent(backupName)
            // A copy left by a write that was cut short is the true original; keep it.
            if !FileManager.default.fileExists(atPath: backupURL.path) {
                let partial = locations.originals.appendingPathComponent(".\(backupName).part")
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.copyItem(at: url, to: partial)
                try FileManager.default.moveItem(at: partial, to: backupURL)
            }
            // Recorded before the book's file changes, so the original can always be found again.
            try db.run("UPDATE files SET backup=? WHERE id=?", [.text(backupName), .int(file.id)])
            book.files[index].originalBackup = backupName
            books[id] = book
        }
        try data.write(to: url, options: .atomic)
        let hash = Self.sha256(data)
        hashes[file.hash] = nil
        hashes[hash] = id
        book.files[index].hash = hash
        book.files[index].size = Int64(data.count)
        try db.run("UPDATE files SET hash=?, size=?, backup=? WHERE id=?", [
            .text(hash), .int(Int64(data.count)), .text(book.files[index].originalBackup ?? ""), .int(file.id),
        ])
        books[id] = book
        return book
    }

    /// Keeps the written file and deletes the kept original.
    public func confirmWrittenDetails(_ id: BookID) throws -> Book {
        guard var book = books[id] else { throw LibraryError.notFound }
        for (i, file) in book.files.enumerated() {
            guard let backup = file.originalBackup else { continue }
            try? FileManager.default.removeItem(at: locations.originals.appendingPathComponent(backup))
            try db.run("UPDATE files SET backup='' WHERE id=?", [.int(file.id)])
            book.files[i].originalBackup = nil
        }
        books[id] = book
        return book
    }

    /// Puts the kept original back in place of the written file.
    public func restoreOriginal(_ id: BookID) throws -> Book {
        guard var book = books[id], let i = book.files.firstIndex(where: { $0.originalBackup != nil }), let backup = book.files[i].originalBackup else {
            throw LibraryError.noOriginal
        }
        let file = book.files[i]
        let url = self.url(for: file)
        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let backupURL = locations.originals.appendingPathComponent(backup)
        let data = try Data(contentsOf: backupURL)
        try data.write(to: url, options: .atomic)
        try FileManager.default.removeItem(at: backupURL)
        let hash = Self.sha256(data)
        try db.run("UPDATE files SET backup='', hash=?, size=? WHERE id=?", [.text(hash), .int(Int64(data.count)), .int(file.id)])
        hashes[file.hash] = nil
        hashes[hash] = id
        book.files[i].originalBackup = nil
        book.files[i].hash = hash
        book.files[i].size = Int64(data.count)
        books[id] = book
        return book
    }

    // MARK: Reading state

    public func readingLocation(_ id: BookID) -> ReadingLocation? {
        var location: ReadingLocation?
        try? db.query("SELECT location FROM reading WHERE book_id=?", [.int(id)]) { row in
            location = try? decoder.decode(ReadingLocation.self, from: Data(row.text(0).utf8))
        }
        return location
    }

    @discardableResult
    public func saveReadingLocation(_ location: ReadingLocation, for id: BookID) throws -> Book? {
        let now = Date()
        try db.transaction {
            try db.run("INSERT INTO reading(book_id, location, updated) VALUES(?,?,?) ON CONFLICT(book_id) DO UPDATE SET location=excluded.location, updated=excluded.updated",
                       [.int(id), .text(json(location)), .double(now.timeIntervalSince1970)])
            try db.run("UPDATE books SET opened=?, progress=? WHERE id=?", [.double(now.timeIntervalSince1970), .double(location.progress), .int(id)])
        }
        books[id]?.lastOpened = now
        books[id]?.progress = location.progress
        return books[id]
    }

    public func annotations(for id: BookID) -> [Annotation] {
        var result: [Annotation] = []
        try? db.query("SELECT id, kind, spine, start, end, text, note, color, created, page FROM annotations WHERE book_id=? ORDER BY spine, start", [.int(id)]) { row in
            result.append(Annotation(id: Int64(row.int(0)), bookID: id, kind: Annotation.Kind(rawValue: row.text(1)) ?? .highlight,
                                     spineIndex: row.int(2), start: row.int(3), end: row.int(4), text: row.text(5), note: row.text(6),
                                     color: row.text(7), created: Date(timeIntervalSince1970: row.double(8)), page: row.optionalInt(9)))
        }
        return result
    }

    public func addAnnotation(_ a: Annotation) throws -> Annotation {
        let id = try db.run("INSERT INTO annotations(book_id, kind, spine, start, end, text, note, color, created, page) VALUES(?,?,?,?,?,?,?,?,?,?)", [
            .int(a.bookID), .text(a.kind.rawValue), .int(Int64(a.spineIndex)), .int(Int64(a.start)), .int(Int64(a.end)), .text(a.text),
            .text(a.note), .text(a.color), .double(a.created.timeIntervalSince1970), a.page.map { .int(Int64($0)) } ?? .null,
        ])
        var copy = a
        copy = Annotation(id: id, bookID: a.bookID, kind: a.kind, spineIndex: a.spineIndex, start: a.start, end: a.end, text: a.text,
                          note: a.note, color: a.color, created: a.created, page: a.page)
        return copy
    }

    public func updateAnnotation(_ a: Annotation) throws {
        try db.run("UPDATE annotations SET note=?, color=? WHERE id=?", [.text(a.note), .text(a.color), .int(a.id)])
    }

    public func deleteAnnotation(_ id: Int64) throws {
        try db.run("DELETE FROM annotations WHERE id=?", [.int(id)])
    }

    // MARK: Collections and saved searches

    public func collections() -> [BookCollection] {
        var result: [BookCollection] = []
        var members: [Int64: [BookID]] = [:]
        try? db.query("SELECT collection_id, book_id FROM collection_books ORDER BY position") { row in
            members[Int64(row.int(0)), default: []].append(Int64(row.int(1)))
        }
        try? db.query("SELECT id, name FROM collections ORDER BY position, name") { row in
            let id = Int64(row.int(0))
            result.append(BookCollection(id: id, name: row.text(1), bookIDs: members[id] ?? []))
        }
        return result
    }

    public func createCollection(_ name: String, bookIDs: [BookID] = []) throws -> BookCollection {
        var collection: BookCollection?
        try db.transaction {
            let id = try db.run("INSERT INTO collections(name, position) VALUES(?, (SELECT COALESCE(MAX(position),0)+1 FROM collections))", [.text(name)])
            for (i, book) in bookIDs.enumerated() {
                try db.run("INSERT OR IGNORE INTO collection_books(collection_id, book_id, position) VALUES(?,?,?)", [.int(id), .int(book), .int(Int64(i))])
            }
            collection = BookCollection(id: id, name: name, bookIDs: bookIDs)
        }
        return collection!
    }

    public func renameCollection(_ id: Int64, to name: String) throws {
        try db.run("UPDATE collections SET name=? WHERE id=?", [.text(name), .int(id)])
    }

    public func deleteCollection(_ id: Int64) throws {
        try db.run("DELETE FROM collections WHERE id=?", [.int(id)])
    }

    public func addToCollection(_ id: Int64, books ids: [BookID]) throws {
        try db.transaction {
            for book in ids {
                try db.run("INSERT OR IGNORE INTO collection_books(collection_id, book_id, position) VALUES(?,?,(SELECT COALESCE(MAX(position),0)+1 FROM collection_books WHERE collection_id=?))",
                           [.int(id), .int(book), .int(id)])
            }
        }
    }

    public func removeFromCollection(_ id: Int64, books ids: [BookID]) throws {
        try db.transaction {
            for book in ids { try db.run("DELETE FROM collection_books WHERE collection_id=? AND book_id=?", [.int(id), .int(book)]) }
        }
    }

    public func savedSearches() -> [SavedSearch] {
        var result: [SavedSearch] = []
        try? db.query("SELECT id, name, query FROM saved_searches ORDER BY position, name") { row in
            result.append(SavedSearch(id: Int64(row.int(0)), name: row.text(1), query: row.text(2)))
        }
        return result
    }

    public func saveSearch(name: String, query: String) throws -> SavedSearch {
        let id = try db.run("INSERT INTO saved_searches(name, query, position) VALUES(?,?,(SELECT COALESCE(MAX(position),0)+1 FROM saved_searches))", [.text(name), .text(query)])
        return SavedSearch(id: id, name: name, query: query)
    }

    public func updateSavedSearch(_ s: SavedSearch) throws {
        try db.run("UPDATE saved_searches SET name=?, query=? WHERE id=?", [.text(s.name), .text(s.query), .int(s.id)])
    }

    public func deleteSavedSearch(_ id: Int64) throws {
        try db.run("DELETE FROM saved_searches WHERE id=?", [.int(id)])
    }

    // MARK: Helpers

    private func json<T: Encodable>(_ value: T) -> String {
        (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Streams a file through SHA-256 without loading it whole.
    public static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
