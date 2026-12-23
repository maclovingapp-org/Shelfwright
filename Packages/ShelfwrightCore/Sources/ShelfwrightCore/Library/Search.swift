import Foundation

/// Search over every detail of every book.
///
/// Plain words match any field. Fields: `title:`, `author:`, `series:`, `tag:`, `publisher:`,
/// `lang:`, `format:`, `isbn:`, `year:`, `rating:` (with `>`, `>=`, `<`, `<=`), `has:cover`,
/// `missing:cover|description|author|language|date`, `read:yes|no`. Quote phrases, `-` excludes.
public struct SearchQuery: Sendable, Equatable {
    public enum Field: String, Sendable, CaseIterable {
        case any, title, author, series, tag, publisher, lang, format, isbn, year, rating, has, missing, read, description
    }

    public struct Term: Sendable, Equatable {
        public var field: Field
        public var value: String
        public var negated: Bool
        public var comparison: String
    }

    public var terms: [Term]
    public var isEmpty: Bool { terms.isEmpty }

    public init(_ text: String) {
        var terms: [Term] = []
        for token in Self.tokenize(text) {
            var raw = token
            var negated = false
            if raw.hasPrefix("-"), raw.count > 1 { negated = true; raw.removeFirst() }
            var field = Field.any
            if let colon = raw.firstIndex(of: ":"), let f = Field(rawValue: raw[..<colon].lowercased()) ?? Self.aliases[raw[..<colon].lowercased()] {
                field = f
                raw = String(raw[raw.index(after: colon)...])
            }
            var comparison = ""
            for op in [">=", "<=", ">", "<", "="] where raw.hasPrefix(op) {
                comparison = op
                raw.removeFirst(op.count)
                break
            }
            let value = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).folded
            if value.isEmpty { continue }
            terms.append(Term(field: field, value: value, negated: negated, comparison: comparison))
        }
        self.terms = terms
    }

    static let aliases: [String: Field] = ["authors": .author, "tags": .tag, "language": .lang, "subject": .tag, "desc": .description, "comments": .description]

    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for c in text {
            if c == "\"" { inQuotes.toggle(); current.append(c); continue }
            if c.isWhitespace && !inQuotes {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(c)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    public func matches(_ entry: SearchIndex.Entry) -> Bool {
        for term in terms {
            let hit = Self.match(term, entry)
            if hit == term.negated { return false }
        }
        return true
    }

    static func match(_ term: Term, _ e: SearchIndex.Entry) -> Bool {
        let v = term.value
        switch term.field {
        case .any: return e.all.contains(v)
        case .title: return e.title.contains(v)
        case .author: return e.authors.contains(v)
        case .series: return e.series.contains(v)
        case .tag: return e.tags.contains { $0 == v || $0.hasPrefix(v) }
        case .publisher: return e.publisher.contains(v)
        case .lang: return e.language == v || e.language.hasPrefix(v + "-") || e.language.hasPrefix(v)
        case .format: return e.formats.contains(v)
        case .isbn: return e.isbn.contains(v.filter { $0.isNumber || $0 == "x" })
        case .description: return e.summary.contains(v)
        case .year:
            guard let year = e.year, let target = Int(v) else { return false }
            return compare(year, target, term.comparison)
        case .rating:
            guard let target = Int(v) else { return false }
            return compare(e.rating, target, term.comparison.isEmpty ? ">=" : term.comparison)
        case .has:
            return !hasMissing(v, e)
        case .missing:
            return hasMissing(v, e)
        case .read:
            let yes = ["yes", "true", "1", "done"].contains(v)
            let started = ["started", "reading"].contains(v)
            if started { return (e.progress ?? 0) > 0 && (e.progress ?? 0) < 0.98 }
            return yes ? (e.progress ?? 0) >= 0.98 : (e.progress ?? 0) < 0.98
        }
    }

    static func hasMissing(_ what: String, _ e: SearchIndex.Entry) -> Bool {
        switch what {
        case "cover": return !e.hasCover
        case "description", "summary": return e.summary.isEmpty
        case "author", "authors": return e.authors.isEmpty
        case "language", "lang": return e.language.isEmpty
        case "date", "year": return e.year == nil
        case "isbn": return e.isbn.isEmpty
        case "series": return e.series.isEmpty
        case "tags", "tag": return e.tags.isEmpty
        case "details": return e.missingDetails
        default: return false
        }
    }

    static func compare(_ a: Int, _ b: Int, _ op: String) -> Bool {
        switch op {
        case ">": a > b
        case ">=": a >= b
        case "<": a < b
        case "<=": a <= b
        default: a == b
        }
    }
}

/// Precomputed, folded text per book so a search over 10,000 books is a quick linear scan.
public struct SearchIndex: Sendable {
    public struct Entry: Sendable {
        public let id: BookID
        let title: String
        let authors: String
        let series: String
        let tags: [String]
        let publisher: String
        let language: String
        let formats: String
        let isbn: String
        let summary: String
        let all: String
        let year: Int?
        let rating: Int
        let hasCover: Bool
        let progress: Double?
        let missingDetails: Bool

        public init(_ book: Book) {
            let m = book.metadata
            id = book.id
            title = (m.title + " " + m.subtitle).folded
            authors = m.authors.joined(separator: " ; ").folded
            series = m.series.folded
            tags = m.tags.map(\.folded)
            publisher = m.publisher.folded
            language = m.language.folded
            formats = book.formats.map(\.rawValue).joined(separator: " ")
            isbn = m.identifiers.values.joined(separator: " ").folded
            summary = m.summary.folded
            all = [title, authors, series, tags.joined(separator: " "), publisher, isbn, formats].joined(separator: " \u{1} ")
            year = m.year
            rating = m.rating
            hasCover = book.hasCover
            progress = book.progress
            missingDetails = !m.missingFields.isEmpty
        }
    }

    public private(set) var entries: [BookID: Entry] = [:]

    public init(_ books: [Book] = []) {
        for b in books { entries[b.id] = Entry(b) }
    }

    public mutating func update(_ book: Book) { entries[book.id] = Entry(book) }
    public mutating func remove(_ id: BookID) { entries[id] = nil }

    public func search(_ query: SearchQuery, in ids: [BookID]? = nil) -> Set<BookID> {
        if query.isEmpty { return Set(ids ?? Array(entries.keys)) }
        var result = Set<BookID>()
        if let ids {
            for id in ids { if let e = entries[id], query.matches(e) { result.insert(id) } }
        } else {
            for (id, e) in entries where query.matches(e) { result.insert(id) }
        }
        return result
    }
}

/// Groups of books that look like the same work.
public enum DuplicateFinder {
    public struct Group: Sendable, Hashable, Identifiable {
        public enum Reason: String, Sendable { case identicalFile, sameISBN, sameTitleAndAuthor }
        public var id: String { reason.rawValue + ":" + bookIDs.map(String.init).joined(separator: ",") }
        public var reason: Reason
        public var bookIDs: [BookID]
    }

    public static func find(_ books: [Book]) -> [Group] {
        var groups: [Group] = []
        var grouped = Set<BookID>()

        func collect(_ reason: Group.Reason, key: (Book) -> [String]) {
            var buckets: [String: [BookID]] = [:]
            for b in books where !grouped.contains(b.id) {
                for k in Set(key(b)) where !k.isEmpty { buckets[k, default: []].append(b.id) }
            }
            for ids in buckets.values where ids.count > 1 {
                let unique = Array(Set(ids)).sorted()
                guard unique.count > 1, !unique.allSatisfy(grouped.contains) else { continue }
                groups.append(Group(reason: reason, bookIDs: unique))
                grouped.formUnion(unique)
            }
        }
        collect(.identicalFile) { $0.files.map(\.hash) }
        collect(.sameISBN) { b in b.metadata.isbn.flatMap(ISBN.to13).map { [$0] } ?? [] }
        collect(.sameTitleAndAuthor) { b in [titleKey(b)] }
        return groups.sorted { ($0.bookIDs.first ?? 0) < ($1.bookIDs.first ?? 0) }
    }

    /// "pride prejudice|austen": title without articles or punctuation, plus the first author's surname.
    static func titleKey(_ b: Book) -> String {
        let stop: Set<String> = ["the", "a", "an", "le", "la", "les", "der", "die", "das", "el", "and", "&", "of"]
        let title = b.metadata.title.folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !stop.contains($0) }
            .joined(separator: " ")
        guard !title.isEmpty else { return "" }
        let author = b.metadata.authors.first.map { AuthorName.surname($0).folded } ?? ""
        return title + "|" + author
    }
}
