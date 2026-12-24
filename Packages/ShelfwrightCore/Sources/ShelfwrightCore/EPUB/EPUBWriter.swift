import Foundation

/// Writes details back into an existing EPUB and builds new EPUBs (for conversions).
public enum EPUBWriter {
    static let dcNS = "http://purl.org/dc/elements/1.1/"
    static let opfNS = "http://www.idpf.org/2007/opf"

    /// Returns a copy of `book` with `metadata` (and optionally a new cover) written into its package
    /// document. The original archive is untouched; the caller decides where the result goes.
    public static func rewrite(_ book: EPUBBook, metadata: BookMetadata, cover: Data? = nil) throws -> Data {
        let opf = try XML.document(book.packageXML, tidy: true)
        guard let package = opf.rootElement() else { throw EPUBError.invalidPackage("no root") }
        let isEPUB3 = book.version.hasPrefix("3")
        let uniqueID = book.uniqueIdentifierID
        var replacements: [String: Data] = [:]

        // Cover first, because it may add a manifest item and a meta.
        var coverManifestID: String?
        if let cover, let ext = MediaType.imageExtension(for: cover) {
            let manifest = package.child(named: "manifest")
            let existing = book.coverPath.flatMap { book.item(path: $0) }
            if let existing, (existing.path as NSString).pathExtension.lowercased().replacingOccurrences(of: "jpeg", with: "jpg") == ext {
                replacements[existing.path] = cover
                coverManifestID = existing.id
            } else {
                let id = "shelfwright-cover"
                let fileName = "shelfwright-cover.\(ext)"
                let path = (book.packageDirectory.isEmpty ? "" : book.packageDirectory + "/") + fileName
                for item in manifest?.children(named: "item") ?? [] {
                    if let props = item.attr("properties"), props.contains("cover-image") {
                        let rest = props.split(separator: " ").filter { $0 != "cover-image" }.joined(separator: " ")
                        if rest.isEmpty { item.removeAttribute(forName: "properties") } else { item.attribute(forName: "properties")?.stringValue = rest }
                    }
                    if item.attr("id") == id { manifest?.removeChild(at: item.index) }
                }
                let element = XMLElement(name: "item")
                element.setAttributesWith(["id": id, "href": fileName, "media-type": MediaType.guess(fileName)])
                if isEPUB3 { element.addAttribute(XMLNode.attribute(withName: "properties", stringValue: "cover-image") as! XMLNode) }
                manifest?.addChild(element)
                replacements[path] = cover
                coverManifestID = id
            }
        }

        guard let oldMeta = package.child(named: "metadata") else { throw EPUBError.invalidPackage("no metadata") }
        let refines = OPFMetadata.refinements(oldMeta)
        var removedIDs = Set<String>()
        var kept: [String] = []
        var uniqueElement: String?
        for node in oldMeta.children ?? [] {
            guard let element = node as? XMLElement else {
                if node.kind == .comment { kept.append(node.xmlString) }
                continue
            }
            let local = element.localName ?? element.name ?? ""
            let id = element.attr("id")
            let isDC = element.uri == dcNS || (element.name ?? "").hasPrefix("dc:")
            if isDC {
                if local == "identifier", id != nil, id == uniqueID {
                    uniqueElement = element.xmlString
                    continue
                }
                if local == "creator" {
                    let role = element.attr("role") ?? id.flatMap { refines[$0]?["role"] }
                    if role != nil && role != "aut" { kept.append(element.xmlString); continue }
                }
                if ["title", "creator", "publisher", "date", "language", "description", "subject", "identifier"].contains(local) {
                    if let id { removedIDs.insert(id) }
                    continue
                }
                kept.append(element.xmlString)
                continue
            }
            if local == "meta" {
                let name = element.attr("name") ?? ""
                let property = element.attr("property") ?? ""
                if ["calibre:series", "calibre:series_index", "calibre:rating"].contains(name) { continue }
                if name == "cover", coverManifestID != nil { continue }
                if property == "dcterms:modified" || property == "belongs-to-collection" {
                    if let id { removedIDs.insert(id) }
                    continue
                }
                if let ref = element.attr("refines") {
                    let target = ref.hasPrefix("#") ? String(ref.dropFirst()) : ref
                    if removedIDs.contains(target) { continue }
                    if element.attr("property") == "collection-type" || element.attr("property") == "group-position" { continue }
                }
            }
            kept.append(element.xmlString)
        }
        // A second pass for refinements that came before the element they refine.
        kept = kept.filter { xml in
            guard xml.contains("refines=") else { return true }
            return !removedIDs.contains { xml.contains("refines=\"#\($0)\"") }
        }

        let generated = metadataXML(metadata, epub3: isEPUB3, coverID: coverManifestID, includeModified: isEPUB3)
        let unique = uniqueElement ?? ""
        let xml = "<metadata xmlns=\"\(opfNS)\" xmlns:dc=\"\(dcNS)\" xmlns:opf=\"\(opfNS)\">\(unique)\(generated)\(kept.joined())</metadata>"
        let newMeta: XMLElement
        do {
            newMeta = try XMLElement(xmlString: xml)
        } catch {
            newMeta = try XMLElement(xmlString: "<metadata xmlns=\"\(opfNS)\" xmlns:dc=\"\(dcNS)\" xmlns:opf=\"\(opfNS)\">\(unique)\(generated)</metadata>")
        }
        package.replaceChild(at: oldMeta.index, with: newMeta)
        replacements[book.packagePath] = opf.xmlData(options: [.nodeCompactEmptyElement])
        return try repack(book.archive, replacing: replacements)
    }

    /// Re-zips an archive with some entries replaced or added, `mimetype` first and stored.
    static func repack(_ archive: ZipArchive, replacing: [String: Data], removing: Set<String> = []) throws -> Data {
        var writer = ZipWriter()
        try writer.add("mimetype", data: Data("application/epub+zip".utf8), compress: false)
        var done = Set<String>(["mimetype"])
        for entry in archive.entries where !entry.isDirectory && !done.contains(entry.path) && !removing.contains(entry.path) {
            if let data = replacing[entry.path] {
                try writer.add(entry.path, data: data, compress: !isPrecompressed(entry.path))
            } else {
                try writer.add(entry, from: archive)
            }
            done.insert(entry.path)
        }
        for (path, data) in replacing.sorted(by: { $0.key < $1.key }) where !done.contains(path) {
            try writer.add(path, data: data, compress: !isPrecompressed(path))
        }
        return writer.finish()
    }

    static func isPrecompressed(_ path: String) -> Bool {
        ["jpg", "jpeg", "png", "gif", "woff", "woff2", "mp3", "mp4", "m4a"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Dublin Core and meta elements for `m`. EPUB 3 uses refinements; EPUB 2 uses opf: attributes.
    static func metadataXML(_ m: BookMetadata, epub3: Bool, coverID: String?, includeModified: Bool, uniqueID: (id: String, value: String)? = nil) -> String {
        var x = ""
        if let uniqueID {
            x += "<dc:identifier id=\"\(uniqueID.id.xmlEscaped)\">\(uniqueID.value.xmlEscaped)</dc:identifier>"
        }
        x += "<dc:title id=\"sw-title\">\(m.title.xmlEscaped)</dc:title>"
        if !m.subtitle.isEmpty {
            if epub3 {
                x += "<meta refines=\"#sw-title\" property=\"title-type\">main</meta>"
                x += "<dc:title id=\"sw-subtitle\">\(m.subtitle.xmlEscaped)</dc:title>"
                x += "<meta refines=\"#sw-subtitle\" property=\"title-type\">subtitle</meta>"
            } else {
                // EPUB 2 has no subtitle; most readers show one title, so keep the subtitle in a second title.
                x += "<dc:title>\(m.subtitle.xmlEscaped)</dc:title>"
            }
        }
        for (i, author) in m.authors.enumerated() {
            let fileAs = AuthorName.sortKey(author).xmlEscaped
            if epub3 {
                x += "<dc:creator id=\"sw-creator\(i)\">\(author.xmlEscaped)</dc:creator>"
                x += "<meta refines=\"#sw-creator\(i)\" property=\"role\" scheme=\"marc:relators\">aut</meta>"
                x += "<meta refines=\"#sw-creator\(i)\" property=\"file-as\">\(fileAs)</meta>"
            } else {
                x += "<dc:creator opf:role=\"aut\" opf:file-as=\"\(fileAs)\">\(author.xmlEscaped)</dc:creator>"
            }
        }
        if !m.publisher.isEmpty { x += "<dc:publisher>\(m.publisher.xmlEscaped)</dc:publisher>" }
        if !m.published.isEmpty { x += "<dc:date>\(m.published.xmlEscaped)</dc:date>" }
        x += "<dc:language>\((m.language.isEmpty ? "und" : m.language).xmlEscaped)</dc:language>"
        if !m.summary.isEmpty { x += "<dc:description>\(m.summary.xmlEscaped)</dc:description>" }
        for tag in m.tags { x += "<dc:subject>\(tag.xmlEscaped)</dc:subject>" }
        for (scheme, value) in m.identifiers.sorted(by: { $0.key < $1.key }) {
            if let uniqueID, value == uniqueID.value { continue }
            switch scheme {
            case "isbn": x += epub3 ? "<dc:identifier>urn:isbn:\(value.xmlEscaped)</dc:identifier>" : "<dc:identifier opf:scheme=\"ISBN\">\(value.xmlEscaped)</dc:identifier>"
            case "uuid": x += "<dc:identifier>urn:uuid:\(value.xmlEscaped)</dc:identifier>"
            case "id": continue
            default: x += epub3 ? "<dc:identifier>\(scheme.xmlEscaped):\(value.xmlEscaped)</dc:identifier>" : "<dc:identifier opf:scheme=\"\(scheme.xmlEscaped)\">\(value.xmlEscaped)</dc:identifier>"
            }
        }
        if !m.series.isEmpty {
            x += "<meta name=\"calibre:series\" content=\"\(m.series.xmlEscaped)\"/>"
            if let index = m.seriesIndex { x += "<meta name=\"calibre:series_index\" content=\"\(formatIndex(index))\"/>" }
            if epub3 {
                x += "<meta property=\"belongs-to-collection\" id=\"sw-series\">\(m.series.xmlEscaped)</meta>"
                x += "<meta refines=\"#sw-series\" property=\"collection-type\">series</meta>"
                if let index = m.seriesIndex { x += "<meta refines=\"#sw-series\" property=\"group-position\">\(formatIndex(index))</meta>" }
            }
        }
        if m.rating > 0 { x += "<meta name=\"calibre:rating\" content=\"\(m.rating * 2)\"/>" }
        if let coverID { x += "<meta name=\"cover\" content=\"\(coverID.xmlEscaped)\"/>" }
        if includeModified {
            let stamp = ISO8601DateFormatter().string(from: Date())
            x += "<meta property=\"dcterms:modified\">\(stamp)</meta>"
        }
        return x
    }

    public static func formatIndex(_ value: Double) -> String {
        Int(exactly: value).map { String($0) } ?? String(format: "%g", value)
    }
}

/// Builds a fresh EPUB 3 (with an EPUB 2 NCX for older readers) from converted parts.
public struct EPUBBuilder {
    public struct Document {
        public var path: String      // relative to the content root, e.g. "text/part0001.xhtml"
        public var xhtml: String
        public var title: String?
        public var linear: Bool = true
        public init(path: String, xhtml: String, title: String? = nil, linear: Bool = true) {
            self.path = path
            self.xhtml = xhtml
            self.title = title
            self.linear = linear
        }
    }

    public struct Resource {
        public var path: String
        public var data: Data
        public var mediaType: String
        public init(path: String, data: Data, mediaType: String? = nil) {
            self.path = path
            self.data = data
            self.mediaType = mediaType ?? MediaType.guess(path)
        }
    }

    public var metadata: BookMetadata
    public var documents: [Document] = []
    public var resources: [Resource] = []
    public var cover: Data?
    /// hrefs relative to the content root.
    public var toc: [TOCEntry] = []
    public var identifier: String

    let root = "OEBPS"

    public init(metadata: BookMetadata, identifier: String? = nil) {
        self.metadata = metadata
        self.identifier = identifier ?? metadata.identifiers["uuid"].map { "urn:uuid:" + $0 } ?? "urn:uuid:" + UUID().uuidString.lowercased()
    }

    public func build() throws -> Data {
        var writer = ZipWriter()
        try writer.add("mimetype", data: Data("application/epub+zip".utf8), compress: false)
        try writer.add("META-INF/container.xml", string: """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="\(root)/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """)

        var manifest: [String] = []
        var spine: [String] = []
        var docs = documents
        var coverID: String?
        if let cover, let ext = MediaType.imageExtension(for: cover) {
            let imagePath = "images/cover.\(ext)"
            try writer.add("\(root)/\(imagePath)", data: cover, compress: false)
            manifest.append("<item id=\"cover-image\" href=\"\(imagePath)\" media-type=\"\(MediaType.guess(imagePath))\" properties=\"cover-image\"/>")
            coverID = "cover-image"
            let size = ImageSize.read(cover) ?? (600, 900)
            docs.insert(Document(path: "text/cover.xhtml", xhtml: Self.coverPage(imageHref: "../\(imagePath)", width: size.0, height: size.1), title: nil, linear: true), at: 0)
        }
        for (i, doc) in docs.enumerated() {
            let id = "doc\(i)"
            let props = doc.xhtml.contains("<svg") ? " properties=\"svg\"" : ""
            manifest.append("<item id=\"\(id)\" href=\"\(Self.encode(doc.path))\" media-type=\"application/xhtml+xml\"\(props)/>")
            spine.append("<itemref idref=\"\(id)\"\(doc.linear ? "" : " linear=\"no\"")/>")
            try writer.add("\(root)/\(doc.path)", string: doc.xhtml)
        }
        for (i, resource) in resources.enumerated() {
            manifest.append("<item id=\"res\(i)\" href=\"\(Self.encode(resource.path))\" media-type=\"\(resource.mediaType)\"/>")
            try writer.add("\(root)/\(resource.path)", data: resource.data, compress: !EPUBWriter.isPrecompressed(resource.path))
        }
        var contents = toc
        if contents.isEmpty {
            contents = documents.enumerated().compactMap { i, d in
                d.linear ? TOCEntry(title: d.title ?? "Section \(i + 1)", href: d.path) : nil
            }
        }
        manifest.append("<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>")
        manifest.append("<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>")
        try writer.add("\(root)/nav.xhtml", string: Self.navDocument(contents, title: metadata.title, language: metadata.language))
        try writer.add("\(root)/toc.ncx", string: Self.ncxDocument(contents, title: metadata.title, identifier: identifier))

        let meta = EPUBWriter.metadataXML(metadata, epub3: true, coverID: coverID, includeModified: true, uniqueID: ("bookid", identifier))
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="\((metadata.language.isEmpty ? "en" : metadata.language).xmlEscaped)">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">\(meta)</metadata>
        <manifest>
        \(manifest.joined(separator: "\n"))
        </manifest>
        <spine toc="ncx">
        \(spine.joined(separator: "\n"))
        </spine>
        </package>
        """
        try writer.add("\(root)/content.opf", string: opf)
        return writer.finish()
    }

    static func encode(_ path: String) -> String {
        (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path).xmlEscaped
    }

    static func coverPage(imageHref: String, width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>Cover</title><style>html,body{margin:0;padding:0;height:100%;text-align:center}svg{height:100%;width:100%}</style></head>
        <body epub:type="cover"><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" version="1.1" viewBox="0 0 \(width) \(height)" preserveAspectRatio="xMidYMid meet"><image width="\(width)" height="\(height)" xlink:href="\(imageHref.xmlEscaped)"/></svg></body>
        </html>
        """
    }

    static func navDocument(_ toc: [TOCEntry], title: String, language: String) -> String {
        func list(_ entries: [TOCEntry]) -> String {
            "<ol>" + entries.map { e in
                "<li><a href=\"\(encode(e.href).replacingOccurrences(of: "%23", with: "#"))\">\(e.title.xmlEscaped)</a>\(e.children.isEmpty ? "" : list(e.children))</li>"
            }.joined() + "</ol>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\((language.isEmpty ? "en" : language).xmlEscaped)">
        <head><title>\(title.xmlEscaped)</title></head>
        <body><nav epub:type="toc" id="toc"><h1>Contents</h1>\(list(toc))</nav></body>
        </html>
        """
    }

    static func ncxDocument(_ toc: [TOCEntry], title: String, identifier: String) -> String {
        var order = 0
        func points(_ entries: [TOCEntry]) -> String {
            entries.map { e in
                order += 1
                let n = order
                return "<navPoint id=\"np\(n)\" playOrder=\"\(n)\"><navLabel><text>\(e.title.xmlEscaped)</text></navLabel><content src=\"\(encode(e.href).replacingOccurrences(of: "%23", with: "#"))\"/>\(points(e.children))</navPoint>"
            }.joined()
        }
        let map = points(toc)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <head><meta name="dtb:uid" content="\(identifier.xmlEscaped)"/><meta name="dtb:depth" content="2"/><meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>
        <docTitle><text>\(title.xmlEscaped)</text></docTitle>
        <navMap>\(map)</navMap>
        </ncx>
        """
    }

    /// Wraps body markup as a complete XHTML document.
    public static func xhtml(title: String, body: String, stylesheets: [String] = [], language: String = "en") -> String {
        let links = stylesheets.map { "<link rel=\"stylesheet\" type=\"text/css\" href=\"\(encode($0))\"/>" }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language.xmlEscaped)" xml:lang="\(language.xmlEscaped)">
        <head><meta charset="utf-8"/><title>\(title.xmlEscaped)</title>\(links)</head>
        <body>\(body)</body>
        </html>
        """
    }
}

/// Pixel size of an image without decoding it.
public enum ImageSize {
    public static func read(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }
}

import ImageIO
