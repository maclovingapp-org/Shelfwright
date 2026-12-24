import Foundation

/// A candidate edition from Open Library, ready to compare with the book's current details.
public struct LookupCandidate: Sendable, Identifiable, Hashable {
    public var id: String
    public var metadata: BookMetadata
    public var coverURL: URL?
    public var sourceURL: URL?
}

public enum LookupError: Error, LocalizedError, Equatable {
    case nothingToSearch
    case offline
    case server(Int)
    case notFound

    public var errorDescription: String? {
        switch self {
        case .nothingToSearch: "Add an ISBN, or a title and author, to look this book up."
        case .offline: "Open Library can't be reached. Check the internet connection and try again."
        case .server(let code): "Open Library answered with an error (\(code)). Try again later."
        case .notFound: "Open Library has no match for this book."
        }
    }
}

/// Looks up book details and covers on Open Library (openlibrary.org/developers/api).
/// Sends only an ISBN, or a title and author. Nothing else about the person or their library.
public struct OpenLibrary: Sendable {
    public var session: URLSession
    public var base = URL(string: "https://openlibrary.org")!
    public var covers = URL(string: "https://covers.openlibrary.org")!
    static let userAgent = "Shelfwright/1.0 (+https://macloving.app/apps/shelfwright)"

    /// Keeps nothing on disk: no cookies, and no record of which books were looked up.
    private static let privateSession = URLSession(configuration: .ephemeral)

    public init(session: URLSession? = nil) { self.session = session ?? Self.privateSession }

    /// The request a lookup would send, so tests and the interface can show exactly what leaves the Mac.
    public func requests(isbn: String?, title: String, author: String) -> [URL] {
        if let isbn = isbn.flatMap(ISBN.normalize) {
            return [base.appendingPathComponent("isbn/\(isbn).json")]
        }
        var c = URLComponents(url: base.appendingPathComponent("search.json"), resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "title", value: title)]
        if !author.isEmpty { items.append(URLQueryItem(name: "author", value: author)) }
        items.append(URLQueryItem(name: "limit", value: "8"))
        items.append(URLQueryItem(name: "fields", value: "key,title,subtitle,author_name,first_publish_year,publish_date,publisher,isbn,cover_i,language,subject,number_of_pages_median,edition_key"))
        c.queryItems = items
        return [c.url!]
    }

    public func lookup(_ m: BookMetadata) async throws -> [LookupCandidate] {
        let title = m.title.trimmed, author = m.authors.first ?? ""
        if let isbn = m.isbn {
            if let byISBN = try? await edition(isbn: isbn) { return [byISBN] }
        }
        guard !title.isEmpty else { throw LookupError.nothingToSearch }
        let url = requests(isbn: nil, title: title, author: author)[0]
        let json = try await fetch(url)
        guard let docs = json["docs"] as? [[String: Any]], !docs.isEmpty else { throw LookupError.notFound }
        return docs.prefix(8).map(candidate(fromSearchDoc:))
    }

    func edition(isbn: String) async throws -> LookupCandidate {
        let json = try await fetch(requests(isbn: isbn, title: "", author: "")[0])
        var m = BookMetadata()
        m.title = json["title"] as? String ?? ""
        m.subtitle = json["subtitle"] as? String ?? ""
        m.publisher = (json["publishers"] as? [String])?.first ?? ""
        m.published = OPFMetadata.normalizeDate(json["publish_date"] as? String ?? "")
        m.pageCount = json["number_of_pages"] as? Int
        m.identifiers["isbn"] = ISBN.normalize(isbn) ?? isbn
        if let key = json["key"] as? String { m.identifiers["openlibrary"] = key.replacingOccurrences(of: "/books/", with: "") }
        if let langs = json["languages"] as? [[String: Any]], let key = langs.first?["key"] as? String {
            m.language = CalibreLibrary.languageCode(key.replacingOccurrences(of: "/languages/", with: ""))
        }
        // Authors and description live on separate records.
        if let authors = json["authors"] as? [[String: Any]] {
            for a in authors.prefix(4) {
                if let key = a["key"] as? String, let author = try? await fetch(base.appendingPathComponent("\(key).json")), let name = author["name"] as? String {
                    m.authors.append(name)
                }
            }
        }
        if let works = json["works"] as? [[String: Any]], let key = works.first?["key"] as? String,
           let work = try? await fetch(base.appendingPathComponent("\(key).json")) {
            if let d = work["description"] as? String { m.summary = d }
            if let d = (work["description"] as? [String: Any])?["value"] as? String { m.summary = d }
            if let subjects = work["subjects"] as? [String] { m.tags = Array(subjects.prefix(8)) }
            if m.authors.isEmpty, let authors = work["authors"] as? [[String: Any]] {
                for a in authors.prefix(4) {
                    if let key = (a["author"] as? [String: Any])?["key"] as? String,
                       let author = try? await fetch(base.appendingPathComponent("\(key).json")), let name = author["name"] as? String {
                        m.authors.append(name)
                    }
                }
            }
        }
        m.summary = Self.cleanDescription(m.summary)
        let cover = (json["covers"] as? [Int])?.first(where: { $0 > 0 }).map { covers.appendingPathComponent("b/id/\($0)-L.jpg") }
        return LookupCandidate(id: "isbn:\(isbn)", metadata: m.normalized(), coverURL: cover,
                               sourceURL: (json["key"] as? String).map { base.appendingPathComponent($0) })
    }

    func candidate(fromSearchDoc doc: [String: Any]) -> LookupCandidate {
        var m = BookMetadata()
        m.title = doc["title"] as? String ?? ""
        m.subtitle = doc["subtitle"] as? String ?? ""
        m.authors = Array((doc["author_name"] as? [String] ?? []).prefix(4))
        if let year = doc["first_publish_year"] as? Int { m.published = String(year) }
        m.publisher = (doc["publisher"] as? [String])?.first ?? ""
        if let isbn = (doc["isbn"] as? [String])?.compactMap(ISBN.normalize).first(where: { $0.count == 13 }) ?? (doc["isbn"] as? [String])?.compactMap(ISBN.normalize).first {
            m.identifiers["isbn"] = isbn
        }
        if let key = doc["key"] as? String { m.identifiers["openlibrary"] = key.replacingOccurrences(of: "/works/", with: "") }
        if let lang = (doc["language"] as? [String])?.first { m.language = CalibreLibrary.languageCode(lang) }
        m.tags = Array((doc["subject"] as? [String] ?? []).prefix(8))
        m.pageCount = doc["number_of_pages_median"] as? Int
        let cover = (doc["cover_i"] as? Int).map { covers.appendingPathComponent("b/id/\($0)-L.jpg") }
        return LookupCandidate(id: (doc["key"] as? String) ?? UUID().uuidString, metadata: m.normalized(), coverURL: cover,
                               sourceURL: (doc["key"] as? String).map { base.appendingPathComponent($0) })
    }

    /// Fetches a cover image. Open Library returns a 1×1 GIF when there is none; that counts as no cover.
    public func cover(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1000, MediaType.imageExtension(for: data) != nil else { return nil }
        return data
    }

    func fetch(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw LookupError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw LookupError.notFound }
        guard status == 200 else { throw LookupError.server(status) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LookupError.notFound }
        return object
    }

    static func cleanDescription(_ text: String) -> String {
        // Open Library descriptions often end with a source line or markdown links.
        var t = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        if let r = t.range(of: "\n----------", options: .literal) { t = String(t[..<r.lowerBound]) }
        return HTMLText.plain(t)
    }
}

/// Which fields differ between the current details and a candidate, for the comparison view.
public enum MetadataField: String, CaseIterable, Sendable, Identifiable {
    case title, subtitle, authors, series, publisher, published, language, isbn, summary, tags
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .title: "Title"
        case .subtitle: "Subtitle"
        case .authors: "Authors"
        case .series: "Series"
        case .publisher: "Publisher"
        case .published: "Date"
        case .language: "Language"
        case .isbn: "ISBN"
        case .summary: "Description"
        case .tags: "Tags"
        }
    }

    public func value(_ m: BookMetadata) -> String {
        switch self {
        case .title: m.title
        case .subtitle: m.subtitle
        case .authors: m.authors.joined(separator: ", ")
        case .series: m.series.isEmpty ? "" : m.series + (m.seriesIndex.map { " #" + EPUBWriter.formatIndex($0) } ?? "")
        case .publisher: m.publisher
        case .published: m.published
        case .language: m.language
        case .isbn: m.isbn ?? ""
        case .summary: m.summary
        case .tags: m.tags.joined(separator: ", ")
        }
    }

    public func apply(from source: BookMetadata, to target: inout BookMetadata) {
        switch self {
        case .title: target.title = source.title
        case .subtitle: target.subtitle = source.subtitle
        case .authors: target.authors = source.authors
        case .series: target.series = source.series; target.seriesIndex = source.seriesIndex
        case .publisher: target.publisher = source.publisher
        case .published: target.published = source.published
        case .language: target.language = source.language
        case .isbn: target.identifiers["isbn"] = source.identifiers["isbn"]
        case .summary: target.summary = source.summary
        case .tags: target.tags = source.tags
        }
    }

    /// Fields where the candidate has something different (and non-empty).
    public static func differences(current: BookMetadata, candidate: BookMetadata) -> [MetadataField] {
        allCases.filter { f in
            let new = f.value(candidate)
            return !new.isEmpty && new.folded != f.value(current).folded
        }
    }
}
