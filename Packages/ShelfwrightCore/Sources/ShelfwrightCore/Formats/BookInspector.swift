import Foundation

/// What Shelfwright learns from a book file when it's added.
public struct InspectedBook: Sendable {
    public var format: BookFormat
    public var metadata: BookMetadata
    public var cover: Data?
    public var protection: ProtectionKind?

    public init(format: BookFormat, metadata: BookMetadata, cover: Data? = nil, protection: ProtectionKind? = nil) {
        self.format = format
        self.metadata = metadata
        self.cover = cover
        self.protection = protection
    }
}

public enum InspectError: Error, LocalizedError, Equatable {
    case unsupported(String)
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported(let ext): "Shelfwright doesn't read .\(ext) files."
        case .damaged(let why): why
        }
    }
}

/// Reads details, cover and protection from any supported file. Protected books are still described
/// (title and cover where the format allows), so they can be catalogued, but never opened or converted.
public enum BookInspector {
    public static func inspect(_ url: URL) throws -> InspectedBook {
        guard let format = BookFormat(url: url) else { throw InspectError.unsupported(url.pathExtension) }
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        var result: InspectedBook
        switch format {
        case .epub:
            do {
                let book = try EPUBBook(url: url)
                result = InspectedBook(format: .epub, metadata: book.metadata, cover: book.coverData(), protection: book.protection)
            } catch let error as EPUBError {
                if case .newerVersion = error { throw InspectError.damaged(error.localizedDescription) }
                throw InspectError.damaged(error.localizedDescription)
            } catch {
                throw InspectError.damaged("The EPUB can't be opened. It may be damaged.")
            }
        case .mobi, .azw3:
            do {
                let file = try MOBIFile(url: url)
                let actual: BookFormat = file.kf8 != nil && file.mobi6 == nil ? .azw3 : (format == .azw3 && file.kf8 != nil ? .azw3 : .mobi)
                result = InspectedBook(format: actual, metadata: file.metadata, cover: file.coverData(), protection: file.isProtected ? .kindle : nil)
            } catch {
                throw InspectError.damaged("The \(format.displayName) file can't be opened. It may be damaged or in an unsupported Kindle format (KFX).")
            }
        case .pdf:
            do {
                let info = try PDFInfo(url: url)
                result = InspectedBook(format: .pdf, metadata: info.metadata, cover: info.isLocked ? nil : PDFInfo.cover(url: url),
                                       protection: info.isLocked ? .passwordPDF : nil)
            } catch {
                throw InspectError.damaged("The PDF can't be opened. It may be damaged.")
            }
        case .cbz:
            do {
                let comic = try ComicArchive(url: url)
                result = InspectedBook(format: .cbz, metadata: comic.metadata, cover: comic.coverData(), protection: nil)
            } catch {
                throw InspectError.damaged("The comic archive can't be opened. It may be damaged.")
            }
        }
        if result.metadata.title.isEmpty { result.metadata.title = fallbackTitle }
        if result.metadata.authors.isEmpty, let guess = guessAuthor(fromFileName: fallbackTitle) {
            result.metadata.authors = [guess.author]
            if result.metadata.title == fallbackTitle { result.metadata.title = guess.title }
        }
        if let cover = result.cover, MediaType.imageExtension(for: cover) == nil { result.cover = nil }
        return result
    }

    /// "Austen, Jane - Emma" or "Jane Austen - Emma" file names.
    static func guessAuthor(fromFileName name: String) -> (author: String, title: String)? {
        let parts = name.components(separatedBy: " - ")
        guard parts.count == 2 else { return nil }
        let a = parts[0].trimmed, t = parts[1].trimmed
        guard !a.isEmpty, !t.isEmpty, a.split(separator: " ").count <= 4 else { return nil }
        return (AuthorName.display(a), t)
    }
}
