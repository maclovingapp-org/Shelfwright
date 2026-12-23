import Foundation

public typealias BookID = Int64

/// A book in the library: details plus one or more files (one per format).
public struct Book: Identifiable, Sendable, Hashable, Codable {
    public let id: BookID
    public var uuid: String
    public var metadata: BookMetadata
    public var files: [BookFile]
    /// Whether a cover image is stored for the book (covers/<uuid>.jpg).
    public var hasCover: Bool
    /// The cover's characteristic colour as 0xRRGGBB, used for its spine.
    public var spineColor: Int?
    public var addedAt: Date
    public var modifiedAt: Date
    public var lastOpened: Date?
    /// Reading progress 0–1, if opened.
    public var progress: Double?
    public var protection: ProtectionKind?

    public init(id: BookID, uuid: String, metadata: BookMetadata, files: [BookFile], hasCover: Bool, spineColor: Int? = nil,
                addedAt: Date, modifiedAt: Date, lastOpened: Date? = nil, progress: Double? = nil, protection: ProtectionKind? = nil) {
        self.id = id
        self.uuid = uuid
        self.metadata = metadata
        self.files = files
        self.hasCover = hasCover
        self.spineColor = spineColor
        self.addedAt = addedAt
        self.modifiedAt = modifiedAt
        self.lastOpened = lastOpened
        self.progress = progress
        self.protection = protection
    }

    public var title: String { metadata.title.isEmpty ? "Untitled" : metadata.title }
    public var authorLine: String {
        metadata.authors.isEmpty ? "Unknown author" : ListFormatter.localizedString(byJoining: metadata.authors)
    }
    public var primaryAuthor: String { metadata.authors.first ?? "Unknown author" }
    public var formats: [BookFormat] { files.map(\.format).sorted() }
    public var primaryFile: BookFile? { files.min { $0.format < $1.format } }
    public func file(_ format: BookFormat) -> BookFile? { files.first { $0.format == format } }
    public var isProtected: Bool { protection != nil }
    public var hasPendingOriginal: Bool { files.contains { $0.originalBackup != nil } }
    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
}

public struct BookFile: Identifiable, Sendable, Hashable, Codable {
    public let id: Int64
    public var format: BookFormat
    /// Managed files: path relative to the library folder. External files: absolute path at import time.
    public var path: String
    public var isManaged: Bool
    /// Security-scoped bookmark for files left where they were.
    public var bookmark: Data?
    public var size: Int64
    public var hash: String
    public var addedAt: Date
    /// While written details await confirmation: the kept original, relative to the originals folder.
    public var originalBackup: String?

    public init(id: Int64, format: BookFormat, path: String, isManaged: Bool, bookmark: Data? = nil, size: Int64, hash: String,
                addedAt: Date, originalBackup: String? = nil) {
        self.id = id
        self.format = format
        self.path = path
        self.isManaged = isManaged
        self.bookmark = bookmark
        self.size = size
        self.hash = hash
        self.addedAt = addedAt
        self.originalBackup = originalBackup
    }
}

public struct BookCollection: Identifiable, Sendable, Hashable, Codable {
    public let id: Int64
    public var name: String
    public var bookIDs: [BookID]
}

public struct SavedSearch: Identifiable, Sendable, Hashable, Codable {
    public let id: Int64
    public var name: String
    public var query: String
}

/// Where the reader was: a position inside one spine document (EPUB), or a page (PDF, comic).
public struct ReadingLocation: Codable, Sendable, Hashable {
    public var spineIndex: Int
    /// Character offset into the document's text (EPUB) or 0.
    public var characterOffset: Int
    /// Page index for PDFs and comics.
    public var page: Int?
    public var progress: Double

    public init(spineIndex: Int = 0, characterOffset: Int = 0, page: Int? = nil, progress: Double = 0) {
        self.spineIndex = spineIndex
        self.characterOffset = characterOffset
        self.page = page
        self.progress = progress
    }
}

public struct Annotation: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case bookmark, highlight }
    public let id: Int64
    public var bookID: BookID
    public var kind: Kind
    public var spineIndex: Int
    public var start: Int
    public var end: Int
    public var text: String
    public var note: String
    public var color: String
    public var created: Date
    public var page: Int?

    public init(id: Int64 = 0, bookID: BookID, kind: Kind, spineIndex: Int, start: Int, end: Int, text: String,
                note: String = "", color: String = "yellow", created: Date = Date(), page: Int? = nil) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.spineIndex = spineIndex
        self.start = start
        self.end = end
        self.text = text
        self.note = note
        self.color = color
        self.created = created
        self.page = page
    }
}

/// How added files are stored.
public enum ImportMode: String, Codable, Sendable, CaseIterable {
    /// Copied into the library folder, organised by author and title.
    case copy
    /// Left where they are; Shelfwright keeps a bookmark.
    case inPlace
}
