import Foundation

public enum EPUBError: Error, Equatable, Sendable, LocalizedError {
    case missingContainer
    case missingPackage(String)
    case invalidPackage(String)
    case protected(ProtectionKind)
    case newerVersion(String)

    public var errorDescription: String? {
        switch self {
        case .missingContainer: "The book has no META-INF/container.xml."
        case .missingPackage(let p): "The book's package file \(p) is missing."
        case .invalidPackage(let why): "The book's package file can't be read (\(why))."
        case .protected(let kind): kind.explanation
        case .newerVersion(let v): "The book uses EPUB \(v), which is newer than Shelfwright understands."
        }
    }
}

public struct ManifestItem: Sendable, Hashable {
    public let id: String
    /// Full path inside the archive.
    public let path: String
    public let mediaType: String
    public let properties: Set<String>
    public let fallback: String?

    public var isContentDocument: Bool {
        mediaType == "application/xhtml+xml" || mediaType == "text/html"
    }

    public var isImage: Bool { mediaType.hasPrefix("image/") }
}

public struct SpineItem: Sendable, Hashable {
    public let idref: String
    public let linear: Bool
}

/// An opened EPUB: archive, package document, metadata, manifest, spine, contents and cover.
/// Written from the EPUB 3.3 recommendation (with EPUB 2 OPF/NCX fallbacks).
public struct EPUBBook: Sendable {
    public let archive: ZipArchive
    public let packagePath: String
    public let version: String
    public let metadata: BookMetadata
    public let manifest: [ManifestItem]
    public let spine: [SpineItem]
    public let toc: [TOCEntry]
    public let coverPath: String?
    public let protection: ProtectionKind?
    /// The id of the package's unique identifier element.
    public let uniqueIdentifierID: String?
    public let packageXML: Data

    public var packageDirectory: String { BookPath.directory(of: packagePath) }

    public init(url: URL) throws {
        try self.init(archive: ZipArchive(url: url))
    }

    public init(archive: ZipArchive) throws {
        self.archive = archive
        guard let containerData = try? archive.read("META-INF/container.xml") else { throw EPUBError.missingContainer }
        let container = try XML.document(containerData, tidy: true)
        guard let rootfile = container.rootElement()?.descendants(named: "rootfile").first(where: {
            ($0.attr("media-type") ?? "application/oebps-package+xml") == "application/oebps-package+xml"
        }), let fullPath = rootfile.attr("full-path"), !fullPath.isEmpty else {
            throw EPUBError.missingContainer
        }
        packagePath = fullPath.removingPercentEncoding ?? fullPath
        guard let opfData = try? archive.read(packagePath) else { throw EPUBError.missingPackage(packagePath) }
        packageXML = opfData
        let opf: XMLDocument
        do { opf = try XML.document(opfData, tidy: true) } catch { throw EPUBError.invalidPackage(error.localizedDescription) }
        guard let package = opf.rootElement(), (package.localName ?? package.name) == "package" else {
            throw EPUBError.invalidPackage("no package element")
        }
        version = package.attr("version") ?? "2.0"
        if let major = Int(version.split(separator: ".").first ?? ""), major > 3 { throw EPUBError.newerVersion(version) }
        uniqueIdentifierID = package.attr("unique-identifier")

        let base = BookPath.directory(of: packagePath)
        var manifest: [ManifestItem] = []
        for item in package.child(named: "manifest")?.children(named: "item") ?? [] {
            guard let id = item.attr("id"), let href = item.attr("href") else { continue }
            let path = BookPath.resolve(href, relativeTo: base).path
            let props = Set((item.attr("properties") ?? "").split(separator: " ").map(String.init))
            manifest.append(ManifestItem(
                id: id, path: path, mediaType: item.attr("media-type") ?? MediaType.guess(path),
                properties: props, fallback: item.attr("fallback")
            ))
        }
        self.manifest = manifest
        let spineElement = package.child(named: "spine")
        spine = (spineElement?.children(named: "itemref") ?? []).compactMap { ref in
            guard let idref = ref.attr("idref") else { return nil }
            return SpineItem(idref: idref, linear: ref.attr("linear") != "no")
        }

        let meta = package.child(named: "metadata") ?? package
        metadata = OPFMetadata.read(meta, uniqueIdentifierID: uniqueIdentifierID)
        coverPath = Self.findCover(package: package, metadata: meta, manifest: manifest, archive: archive)
        protection = Self.detectProtection(archive)

        // Contents: EPUB 3 nav document first, then the EPUB 2 NCX.
        var toc: [TOCEntry] = []
        if let nav = manifest.first(where: { $0.properties.contains("nav") }), let data = try? archive.read(nav.path) {
            toc = NavParser.parseNav(data, path: nav.path)
        }
        if toc.isEmpty {
            let ncxID = spineElement?.attr("toc")
            let ncx = manifest.first(where: { $0.id == ncxID }) ?? manifest.first(where: { $0.mediaType == "application/x-dtbncx+xml" })
            if let ncx, let data = try? archive.read(ncx.path) {
                toc = NavParser.parseNCX(data, path: ncx.path)
            }
        }
        self.toc = toc
    }

    public func item(id: String) -> ManifestItem? { manifest.first { $0.id == id } }
    public func item(path: String) -> ManifestItem? { manifest.first { $0.path == path } }

    /// The spine's content documents, in reading order.
    public var readingOrder: [ManifestItem] {
        spine.compactMap { item(id: $0.idref) }.filter { $0.isContentDocument || $0.mediaType == "image/svg+xml" }
    }

    public func coverData() -> Data? {
        guard let coverPath else { return nil }
        return try? archive.read(coverPath)
    }

    static func findCover(package: XMLElement, metadata: XMLElement, manifest: [ManifestItem], archive: ZipArchive) -> String? {
        if let item = manifest.first(where: { $0.properties.contains("cover-image") }) { return item.path }
        if let coverID = metadata.children(named: "meta").first(where: { $0.attr("name") == "cover" })?.attr("content") {
            if let item = manifest.first(where: { $0.id == coverID && $0.isImage }) { return item.path }
            if let item = manifest.first(where: { $0.path.hasSuffix(coverID) && $0.isImage }) { return item.path }
        }
        // EPUB 2 guide: the cover page's first image.
        if let reference = package.child(named: "guide")?.children(named: "reference").first(where: {
            ["cover", "title-page"].contains($0.attr("type")?.lowercased() ?? "")
        }), let href = reference.attr("href") {
            let page = BookPath.resolve(href, relativeTo: BookPath.directory(of: (manifest.first?.path ?? ""))).path
            let pagePath = manifest.first(where: { $0.path.hasSuffix(page) })?.path ?? page
            if let data = try? archive.read(pagePath), let doc = try? XML.htmlDocument(data), let root = doc.rootElement() {
                let images = root.descendants(named: "img").compactMap { $0.attr("src") }
                    + root.descendants(named: "image").compactMap { $0.attr("href") }
                if let src = images.first {
                    let path = BookPath.resolve(src, relativeTo: BookPath.directory(of: pagePath)).path
                    if archive.contains(path) { return path }
                }
            }
        }
        if let item = manifest.first(where: { $0.isImage && $0.id.lowercased().contains("cover") }) { return item.path }
        if let item = manifest.first(where: { $0.isImage && $0.path.lowercased().contains("cover") }) { return item.path }
        return nil
    }

    /// Detects DRM. Font obfuscation (IDPF and Adobe) is not DRM and is ignored.
    static func detectProtection(_ archive: ZipArchive) -> ProtectionKind? {
        if archive.contains("META-INF/sinf.xml") { return .appleFairPlay }
        if archive.contains("META-INF/license.lcpl") { return .readium }
        if archive.contains("META-INF/rights.xml") { return .adobeAdept }
        guard let data = try? archive.read("META-INF/encryption.xml"),
              let doc = try? XML.document(data, tidy: true), let root = doc.rootElement() else { return nil }
        let fontObfuscation: Set<String> = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        let methods = root.descendants(named: "EncryptionMethod").compactMap { $0.attr("Algorithm") }
        let other = methods.filter { !fontObfuscation.contains($0) }
        if other.isEmpty { return nil }
        let keyInfo = root.descendants(named: "KeyInfo").map { $0.xmlString }.joined()
        if keyInfo.contains("adobe") || keyInfo.contains("ns.adobe.com/adept") { return .adobeAdept }
        if keyInfo.contains("readium") { return .readium }
        return .unknown
    }
}

/// Reads and writes OPF metadata (Dublin Core plus EPUB 3 refinements and the widely used
/// `calibre:series` meta convention, which e-readers such as Kobo and KOReader understand).
enum OPFMetadata {
    static func read(_ meta: XMLElement, uniqueIdentifierID: String?) -> BookMetadata {
        var m = BookMetadata()
        let refines = refinements(meta)

        // Titles: main title first; EPUB 3 title-type refinements pick out the subtitle.
        let titles = meta.children(named: "title")
        for t in titles {
            let id = t.attr("id")
            let type = id.flatMap { refines[$0]?["title-type"] }
            if type == "subtitle" {
                if m.subtitle.isEmpty { m.subtitle = t.text }
            } else if m.title.isEmpty || type == "main" {
                m.title = t.text
            }
        }
        // Some publishers put "Title: Subtitle" in one title element.
        if m.subtitle.isEmpty, titles.count == 1, let colon = m.title.range(of: ": ") {
            let main = String(m.title[..<colon.lowerBound])
            let sub = String(m.title[colon.upperBound...])
            if main.count >= 3, sub.count >= 3 { m.title = main; m.subtitle = sub }
        }

        for creator in meta.children(named: "creator") {
            let id = creator.attr("id")
            let role = creator.attr("role") ?? id.flatMap { refines[$0]?["role"] }
            if role == nil || role == "aut" {
                let name = creator.text
                if !name.isEmpty { m.authors.append(AuthorName.display(name)) }
            }
        }
        if m.authors.isEmpty, let first = meta.children(named: "creator").first?.text, !first.isEmpty {
            m.authors = [AuthorName.display(first)]
        }
        m.publisher = meta.child(named: "publisher")?.text ?? ""
        if let date = meta.children(named: "date").first(where: { ($0.attr("event") ?? "publication") == "publication" }) ?? meta.child(named: "date") {
            m.published = normalizeDate(date.text)
        }
        m.language = meta.child(named: "language")?.text ?? ""
        m.summary = HTMLText.plain(meta.child(named: "description")?.stringValue ?? "")
        m.tags = meta.children(named: "subject").map(\.text).filter { !$0.isEmpty }

        for identifier in meta.children(named: "identifier") {
            let value = identifier.text
            guard !value.isEmpty else { continue }
            let scheme = (identifier.attr("scheme") ?? identifier.attr("id").flatMap { refines[$0]?["identifier-type"] } ?? "").lowercased()
            let lower = value.lowercased()
            if scheme == "isbn" || lower.hasPrefix("urn:isbn:") || lower.hasPrefix("isbn:") {
                if let isbn = ISBN.normalize(value.replacingOccurrences(of: "isbn:", with: "", options: .caseInsensitive)) { m.identifiers["isbn"] = isbn }
            } else if scheme == "uuid" || lower.hasPrefix("urn:uuid:") {
                m.identifiers["uuid"] = lower.replacingOccurrences(of: "urn:uuid:", with: "")
            } else if scheme == "amazon" || scheme == "asin" || scheme == "mobi-asin" {
                m.identifiers["asin"] = value
            } else if lower.hasPrefix("http"), lower.contains("gutenberg.org") {
                m.identifiers["gutenberg"] = value
            } else if lower.hasPrefix("doi:") || scheme == "doi" {
                m.identifiers["doi"] = value.replacingOccurrences(of: "doi:", with: "", options: .caseInsensitive)
            } else if let isbn = ISBN.normalize(value), value.filter(\.isNumber).count >= 10, !value.contains("-") || value.count <= 17 {
                m.identifiers["isbn"] = isbn
            } else if !scheme.isEmpty, m.identifiers[scheme] == nil {
                m.identifiers[scheme] = value
            } else if identifier.attr("id") == uniqueIdentifierID, m.identifiers["uuid"] == nil {
                m.identifiers["id"] = value
            }
        }

        // Series: calibre convention, then EPUB 3 collections.
        let metas = meta.children(named: "meta")
        if let series = metas.first(where: { $0.attr("name") == "calibre:series" })?.attr("content"), !series.isEmpty {
            m.series = series.collapsingWhitespace
            if let index = metas.first(where: { $0.attr("name") == "calibre:series_index" })?.attr("content") {
                m.seriesIndex = Double(index)
            }
        } else if let collection = metas.first(where: { $0.attr("property") == "belongs-to-collection" }) {
            let id = collection.attr("id")
            let type = id.flatMap { refines[$0]?["collection-type"] }
            if type == nil || type == "series" {
                m.series = collection.text
                m.seriesIndex = id.flatMap { refines[$0]?["group-position"] }.flatMap(Double.init)
            }
        }
        if let rating = metas.first(where: { $0.attr("name") == "calibre:rating" })?.attr("content"), let value = Double(rating), value.isFinite {
            m.rating = Int(min(10, max(0, value)) / 2 + 0.5)
        }
        return m.normalized()
    }

    /// EPUB 3 `<meta refines="#id" property="…">value</meta>` grouped by id.
    static func refinements(_ meta: XMLElement) -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        for m in meta.children(named: "meta") {
            guard let refines = m.attr("refines"), let property = m.attr("property") else { continue }
            let id = refines.hasPrefix("#") ? String(refines.dropFirst()) : refines
            result[id, default: [:]][property] = m.text
        }
        return result
    }

    static func normalizeDate(_ raw: String) -> String {
        let text = raw.trimmed
        if text.count >= 10, text.dropFirst(4).first == "-" { return String(text.prefix(10)) }
        if text.count >= 7, text.dropFirst(4).first == "-" { return String(text.prefix(7)) }
        if let year = text.range(of: #"\d{4}"#, options: .regularExpression) { return String(text[year]) }
        return text
    }
}

/// Converts HTML descriptions to plain text paragraphs.
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        guard html.contains("<") else { return html.trimmed }
        var text = html
        for tag in ["</p>", "<br>", "<br/>", "<br />", "</div>", "</li>", "</h1>", "</h2>", "</h3>"] {
            text = text.replacingOccurrences(of: tag, with: "\n\n", options: .caseInsensitive)
        }
        text = decodeEntities(withoutTags(text))
        let paragraphs = text.components(separatedBy: "\n\n").map(\.collapsingWhitespace).filter { !$0.isEmpty }
        return paragraphs.joined(separator: "\n\n")
    }

    /// Leaves out everything from each `<` to its `>`. One pass: a pattern takes minutes on a text full of `<`.
    static func withoutTags(_ text: String) -> String {
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x3C {
                guard let end = bytes[(i + 1)...].firstIndex(of: 0x3E) else { out.append(contentsOf: bytes[i...]); break }
                if end > i + 1 { i = end + 1; continue }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&nbsp;": " ",
                     "&mdash;": "\u{2014}", "&ndash;": "\u{2013}", "&rsquo;": "\u{2019}", "&lsquo;": "\u{2018}",
                     "&rdquo;": "\u{201D}", "&ldquo;": "\u{201C}", "&hellip;": "\u{2026}"]
        for (k, v) in named where k != "&amp;" { result = result.replacingOccurrences(of: k, with: v) }
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = result as NSString
            var out = ""
            var last = 0
            for match in regex.matches(in: result, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                let hex = ns.substring(with: match.range(at: 1)) == "x"
                let digits = ns.substring(with: match.range(at: 2))
                if let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(value) {
                    out.append(Character(scalar))
                }
                last = match.range.location + match.range.length
            }
            out += ns.substring(from: last)
            result = out
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// Parses EPUB 3 navigation documents and EPUB 2 NCX files into contents entries with archive paths.
enum NavParser {
    static func parseNav(_ data: Data, path: String) -> [TOCEntry] {
        guard let doc = try? XML.htmlDocument(data), let root = doc.rootElement() else { return [] }
        let navs = root.descendants(named: "nav")
        let toc = navs.first(where: { ($0.attr("type") ?? "").contains("toc") }) ?? navs.first
        guard let ol = toc?.descendants(named: "ol").first else { return [] }
        let base = BookPath.directory(of: path)
        func entries(_ list: XMLElement) -> [TOCEntry] {
            list.children(named: "li").compactMap { li in
                let link = li.child(named: "a") ?? li.child(named: "span")
                let title = link?.text ?? ""
                var href = ""
                if let raw = link?.attr("href") {
                    let resolved = BookPath.resolve(raw, relativeTo: base)
                    href = resolved.path + (resolved.fragment.map { "#" + $0 } ?? "")
                }
                let children = li.child(named: "ol").map(entries) ?? []
                if title.isEmpty && children.isEmpty { return nil }
                return TOCEntry(title: title, href: href, children: children)
            }
        }
        return entries(ol)
    }

    static func parseNCX(_ data: Data, path: String) -> [TOCEntry] {
        guard let doc = try? XML.document(data, tidy: true), let root = doc.rootElement(),
              let navMap = root.descendants(named: "navMap").first else { return [] }
        let base = BookPath.directory(of: path)
        func entries(_ parent: XMLElement) -> [TOCEntry] {
            parent.children(named: "navPoint").map { point in
                let title = point.child(named: "navLabel")?.child(named: "text")?.text ?? ""
                var href = ""
                if let src = point.child(named: "content")?.attr("src") {
                    let resolved = BookPath.resolve(src, relativeTo: base)
                    href = resolved.path + (resolved.fragment.map { "#" + $0 } ?? "")
                }
                return TOCEntry(title: title, href: href, children: entries(point))
            }
        }
        return entries(navMap)
    }
}
