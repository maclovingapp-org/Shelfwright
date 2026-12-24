import Foundation

/// The file formats Shelfwright keeps in its library.
public enum BookFormat: String, Codable, Sendable, CaseIterable, Comparable {
    case epub, pdf, mobi, azw3, cbz

    public init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "epub": self = .epub
        case "pdf": self = .pdf
        case "mobi", "prc": self = .mobi
        case "azw3", "azw", "kf8": self = .azw3
        case "cbz": self = .cbz
        default: return nil
        }
    }

    public var fileExtension: String { rawValue }
    public var displayName: String {
        switch self {
        case .epub: "EPUB"
        case .pdf: "PDF"
        case .mobi: "MOBI"
        case .azw3: "AZW3"
        case .cbz: "CBZ"
        }
    }

    /// Order of preference when one book has several formats.
    var rank: Int {
        switch self {
        case .epub: 0
        case .azw3: 1
        case .mobi: 2
        case .pdf: 3
        case .cbz: 4
        }
    }

    public static func < (lhs: BookFormat, rhs: BookFormat) -> Bool { lhs.rank < rhs.rank }

    /// Extensions people can drop or watch for.
    public static let importableExtensions: Set<String> = ["epub", "pdf", "mobi", "prc", "azw3", "azw", "cbz"]
}

/// Everything Shelfwright knows about a book apart from its files and cover.
public struct BookMetadata: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var subtitle: String
    public var authors: [String]
    public var series: String
    public var seriesIndex: Double?
    public var publisher: String
    /// ISO 8601 date or year, as given ("1813", "1813-01-28").
    public var published: String
    /// BCP 47 language tag ("en", "fr-CA").
    public var language: String
    /// Scheme to value, lowercase schemes: "isbn", "asin", "uuid", "doi", "openlibrary"…
    public var identifiers: [String: String]
    /// Plain text (paragraphs separated by blank lines).
    public var summary: String
    public var tags: [String]
    /// 0 (none) to 5 stars.
    public var rating: Int
    public var pageCount: Int?

    public init(
        title: String = "", subtitle: String = "", authors: [String] = [], series: String = "",
        seriesIndex: Double? = nil, publisher: String = "", published: String = "", language: String = "",
        identifiers: [String: String] = [:], summary: String = "", tags: [String] = [], rating: Int = 0,
        pageCount: Int? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.authors = authors
        self.series = series
        self.seriesIndex = seriesIndex
        self.publisher = publisher
        self.published = published
        self.language = language
        self.identifiers = identifiers
        self.summary = summary
        self.tags = tags
        self.rating = rating
        self.pageCount = pageCount
    }

    public var isbn: String? { identifiers["isbn"].flatMap { ISBN.normalize($0) } }

    /// The year part of `published`.
    public var year: Int? {
        let digits = published.prefix(4)
        return digits.count == 4 ? Int(digits) : nil
    }

    /// Fields the "Missing details" check looks at.
    public var missingFields: [String] {
        var missing: [String] = []
        if title.trimmed.isEmpty { missing.append("title") }
        if authors.allSatisfy({ $0.trimmed.isEmpty }) { missing.append("author") }
        if language.trimmed.isEmpty { missing.append("language") }
        if summary.trimmed.isEmpty { missing.append("description") }
        if published.trimmed.isEmpty { missing.append("date") }
        return missing
    }

    /// Cleans whitespace, removes empty authors and tags, and drops duplicate tags.
    public func normalized() -> BookMetadata {
        var copy = self
        copy.title = title.collapsingWhitespace
        copy.subtitle = subtitle.collapsingWhitespace
        copy.authors = authors.map(\.collapsingWhitespace).filter { !$0.isEmpty }
        copy.series = series.collapsingWhitespace
        copy.publisher = publisher.collapsingWhitespace
        copy.published = published.trimmed
        copy.language = language.trimmed
        copy.summary = summary.trimmed
        var seen = Set<String>()
        copy.tags = tags.map(\.collapsingWhitespace).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        copy.rating = min(5, max(0, rating))
        // JSON can't hold an infinite number, and a book whose details can't be saved would lose all of them.
        if let index = seriesIndex, !index.isFinite || abs(index) > 1_000_000 { copy.seriesIndex = nil }
        copy.identifiers = identifiers.reduce(into: [:]) { result, pair in
            let value = pair.value.trimmed
            if !value.isEmpty { result[pair.key.lowercased()] = value }
        }
        return copy
    }
}

/// An entry in a book's table of contents.
public struct TOCEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { href + "|" + title }
    public var title: String
    /// Path inside the book (relative to the archive root) with an optional fragment.
    public var href: String
    public var children: [TOCEntry]

    public init(title: String, href: String, children: [TOCEntry] = []) {
        self.title = title
        self.href = href
        self.children = children
    }

    public var flattened: [(entry: TOCEntry, depth: Int)] {
        var result: [(TOCEntry, Int)] = []
        func walk(_ entries: [TOCEntry], _ depth: Int) {
            for e in entries {
                result.append((e, depth))
                walk(e.children, depth + 1)
            }
        }
        walk([self], 0)
        return result
    }
}

/// Copy protection Shelfwright detects. It never removes it.
public enum ProtectionKind: String, Codable, Sendable {
    case adobeAdept, appleFairPlay, kindle, readium, passwordPDF, unknown

    public var explanation: String {
        switch self {
        case .adobeAdept: "It is protected with Adobe DRM."
        case .appleFairPlay: "It is protected with Apple DRM."
        case .kindle: "It is protected with Kindle DRM."
        case .readium: "It is protected with Readium LCP DRM."
        case .passwordPDF: "It is locked with a password."
        case .unknown: "It is encrypted."
        }
    }
}

public enum ISBN {
    /// Digits (and a trailing X) of a valid ISBN-10 or ISBN-13, else nil.
    public static func normalize(_ raw: String) -> String? {
        var text = raw.lowercased()
        if text.hasPrefix("urn:isbn:") { text = String(text.dropFirst(9)) }
        let chars = text.uppercased().filter { $0.isNumber || $0 == "X" }
        if chars.count == 13, isValid13(chars) { return chars }
        if chars.count == 10, isValid10(chars) { return chars }
        return nil
    }

    static func isValid13(_ s: String) -> Bool {
        let digits = s.compactMap(\.wholeNumberValue)
        guard digits.count == 13 else { return false }
        let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return sum % 10 == 0
    }

    static func isValid10(_ s: String) -> Bool {
        let chars = Array(s)
        guard chars.count == 10 else { return false }
        var sum = 0
        for (i, c) in chars.enumerated() {
            let value: Int
            if c == "X" && i == 9 { value = 10 } else if let d = c.wholeNumberValue { value = d } else { return false }
            sum += value * (10 - i)
        }
        return sum % 11 == 0
    }

    /// ISBN-13 form of a valid ISBN.
    public static func to13(_ isbn: String) -> String? {
        guard let n = normalize(isbn) else { return nil }
        if n.count == 13 { return n }
        let core = "978" + n.prefix(9)
        let digits = core.compactMap(\.wholeNumberValue)
        let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return core + String((10 - sum % 10) % 10)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var collapsingWhitespace: String {
        split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Lowercased, accents removed: what search and duplicate matching compare.
    public var folded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Characters that are unsafe in file names on common file systems, replaced.
    public var safeFileName: String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var cleaned = components(separatedBy: bad).joined(separator: "_").collapsingWhitespace
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.isEmpty { cleaned = "Untitled" }
        if cleaned.utf8.count > 120 {
            cleaned = String(cleaned.prefix(100)).trimmed
        }
        return cleaned
    }

    var xmlEscaped: String {
        var out = ""
        out.reserveCapacity(count)
        for c in self {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }
}

/// Author name helpers ("Jane Austen" ↔ "Austen, Jane").
public enum AuthorName {
    public static func sortKey(_ name: String) -> String {
        let trimmed = name.collapsingWhitespace
        if trimmed.contains(",") { return trimmed }
        let parts = trimmed.split(separator: " ")
        guard parts.count > 1 else { return trimmed }
        let suffixes: Set<String> = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv"]
        var words = parts.map(String.init)
        var suffix = ""
        if let last = words.last, suffixes.contains(last.lowercased()) {
            suffix = " " + words.removeLast()
        }
        guard let surname = words.popLast() else { return trimmed }
        return "\(surname), \(words.joined(separator: " "))\(suffix)"
    }

    /// "Austen, Jane" → "Jane Austen". Leaves names without a comma alone.
    public static func display(_ name: String) -> String {
        let parts = name.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[1].isEmpty, !parts[1].contains(where: \.isNumber) else { return name.collapsingWhitespace }
        return "\(parts[1]) \(parts[0])"
    }

    public static func surname(_ name: String) -> String {
        let key = sortKey(name)
        return String(key.split(separator: ",").first ?? Substring(key)).trimmed
    }
}
