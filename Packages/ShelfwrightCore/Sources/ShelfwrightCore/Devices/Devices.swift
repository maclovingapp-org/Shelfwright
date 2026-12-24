import Foundation

/// E-readers that appear as a disk.
public enum ReaderKind: String, Codable, Sendable, CaseIterable {
    case kobo, kindle, pocketbook, other

    public var displayName: String {
        switch self {
        case .kobo: "Kobo"
        case .kindle: "Kindle"
        case .pocketbook: "PocketBook"
        case .other: "E-reader"
        }
    }

    /// Formats the reader opens, best first.
    public var formats: [BookFormat] {
        switch self {
        case .kobo: [.epub, .pdf, .cbz]
        case .kindle: [.azw3, .mobi, .pdf]
        case .pocketbook: [.epub, .pdf, .azw3, .mobi, .cbz]
        case .other: [.epub, .pdf]
        }
    }

    /// Where books go on the reader, relative to its root.
    public var booksFolder: String {
        switch self {
        case .kobo: ""          // Kobo finds books anywhere; Shelfwright keeps them in the root.
        case .kindle: "documents"
        case .pocketbook: "Books"
        case .other: "Books"
        }
    }
}

/// A mounted e-reader.
public struct ReaderDevice: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var root: URL
    public var kind: ReaderKind
    public var booksFolderName: String

    public init(id: String, name: String, root: URL, kind: ReaderKind, booksFolderName: String) {
        self.id = id
        self.name = name
        self.root = root
        self.kind = kind
        self.booksFolderName = booksFolderName
    }

    public var booksFolder: URL {
        booksFolderName.isEmpty ? root : root.appendingPathComponent(booksFolderName, isDirectory: true)
    }
}

public enum DeviceDetector {
    /// Recognises a reader from the disk's layout. Returns nil for ordinary disks.
    public static func identify(root: URL, volumeName: String? = nil) -> ReaderDevice? {
        let fm = FileManager.default
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(p).path) }
        func directory(_ p: String) -> Bool {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: root.appendingPathComponent(p).path, isDirectory: &isDir) && isDir.boolValue
        }
        let name = volumeName ?? root.lastPathComponent
        let id = (try? root.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? root.path
        var kind: ReaderKind?
        var folder: String?
        if directory(".kobo") {
            kind = .kobo
        } else if directory("documents") && (directory("system") || exists("system/version.txt") || name.lowercased().contains("kindle")) {
            kind = .kindle
        } else if directory("system/config") || exists("system/config/settings") || name.uppercased().hasPrefix("PB") || name.lowercased().contains("pocketbook") {
            kind = .pocketbook
            folder = ["Books", "books", "Book"].first(where: directory) ?? "Books"
        } else if let found = ["Books", "books", "eBooks", "ebooks", "Digital Editions"].first(where: directory) {
            kind = .other
            folder = found
        }
        guard let kind else { return nil }
        return ReaderDevice(id: id, name: name, root: root, kind: kind, booksFolderName: folder ?? kind.booksFolder)
    }

    /// Mounted removable or ejectable volumes that might be readers (before their contents can be read).
    public static func candidateVolumes() -> [(url: URL, name: String)] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsRootFileSystem != true else { return nil }
            guard v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false else { return nil }
            return (url, v.volumeName ?? url.lastPathComponent)
        }
    }
}

/// What sending one book to a reader involves.
public struct SendPlan: Sendable, Hashable {
    public enum Step: Sendable, Hashable {
        case copy(BookFormat)
        case convert(from: BookFormat, to: BookFormat)
        case unsupported(String)
    }

    public var bookID: BookID
    public var step: Step
    public var fileName: String

    public static func make(for book: Book, device: ReaderDevice) -> SendPlan {
        let base = "\(book.title) - \(book.metadata.authors.first ?? "Unknown")".safeFileName
        for format in device.kind.formats where book.file(format) != nil {
            return SendPlan(bookID: book.id, step: .copy(format), fileName: "\(base).\(format.fileExtension)")
        }
        if book.isProtected {
            return SendPlan(bookID: book.id, step: .unsupported("“\(book.title)” is protected by DRM, and the \(device.kind.displayName) can't open its \(book.formats.map(\.displayName).joined(separator: " or ")) file."), fileName: base)
        }
        // Conversions Shelfwright can do, in order of preference.
        let conversions: [(BookFormat, BookFormat)] = [(.epub, .mobi), (.azw3, .epub), (.mobi, .epub), (.cbz, .pdf), (.epub, .pdf)]
        for (from, to) in conversions where book.file(from) != nil && device.kind.formats.contains(to) {
            return SendPlan(bookID: book.id, step: .convert(from: from, to: to), fileName: "\(base).\(to.fileExtension)")
        }
        return SendPlan(bookID: book.id, step: .unsupported("The \(device.kind.displayName) can't open \(book.formats.map(\.displayName).joined(separator: " or ")) files."), fileName: base)
    }
}

public enum DeviceSender {
    /// Copies data onto the reader atomically (a temporary file, then a rename), so an unplugged
    /// reader never ends up with half a book under the final name.
    public static func write(_ data: Data, named fileName: String, to device: ReaderDevice) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: device.booksFolder, withIntermediateDirectories: true)
        let target = device.booksFolder.appendingPathComponent(fileName)
        let temp = device.booksFolder.appendingPathComponent(".\(UUID().uuidString).part")
        do {
            try data.write(to: temp)
            try moveIntoPlace(temp, target)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
        return target
    }

    /// Takes the place of an older copy in one step, so the reader always has a whole book under that name.
    private static func moveIntoPlace(_ temp: URL, _ target: URL) throws {
        guard rename(temp.path, target.path) == 0 else {
            throw CocoaError(errno == ENOSPC ? .fileWriteOutOfSpace : .fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path])
        }
    }

    public static func copy(_ source: URL, named fileName: String, to device: ReaderDevice) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: device.booksFolder, withIntermediateDirectories: true)
        let target = device.booksFolder.appendingPathComponent(fileName)
        let temp = device.booksFolder.appendingPathComponent(".\(UUID().uuidString).part")
        do {
            try fm.copyItem(at: source, to: temp)
            try moveIntoPlace(temp, target)
        } catch {
            // What was copied of the book would only take up the reader's space.
            try? fm.removeItem(at: temp)
            throw error
        }
        return target
    }

    /// Free space on the reader in bytes.
    public static func freeSpace(_ device: ReaderDevice) -> Int64? {
        (try? device.root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map { Int64($0) }
    }

    /// File names of books already on the reader, for marking them in the interface.
    public static func booksOnDevice(_ device: ReaderDevice) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: device.booksFolder.path)) ?? []
        return Set(names.filter { BookFormat.importableExtensions.contains(($0 as NSString).pathExtension.lowercased()) })
    }
}

/// Runs the conversions sending and the Convert menu need, off the main actor.
public enum Converter {
    public enum Failure: Error, LocalizedError {
        case unsupported(BookFormat, BookFormat)
        case protected
        public var errorDescription: String? {
            switch self {
            case .unsupported(let a, let b): "Shelfwright can't convert \(a.displayName) to \(b.displayName)."
            case .protected: "The book is protected by DRM, so it can't be converted."
            }
        }
    }

    /// EPUB to PDF needs the AppKit text system and lives in ShelfwrightRender; every other pair is here.
    public static func convert(_ url: URL, from: BookFormat, to: BookFormat, metadata: BookMetadata, cover: Data?) throws -> Data {
        switch (from, to) {
        case (.mobi, .epub), (.azw3, .epub):
            let file = try MOBIFile(url: url)
            if file.isProtected { throw Failure.protected }
            let epub = try MOBIConverter.epub(from: file)
            // Carry the library's details (which may have been edited) into the result.
            let book = try EPUBBook(archive: ZipArchive(data: epub))
            return try EPUBWriter.rewrite(book, metadata: metadata, cover: cover)
        case (.epub, .mobi):
            let book = try EPUBBook(url: url)
            if book.protection != nil { throw Failure.protected }
            return try MOBIWriter.mobi(from: book, metadata: metadata, cover: cover)
        case (.epub, .epub):
            let data = try Data(contentsOf: url)
            let book = try EPUBBook(archive: ZipArchive(data: data))
            if book.protection != nil { throw Failure.protected }
            return try EPUBTidy.tidy(data).data
        case (.cbz, .pdf):
            return try ComicToPDF.pdf(from: ComicArchive(url: url), title: metadata.title)
        default:
            throw Failure.unsupported(from, to)
        }
    }
}
