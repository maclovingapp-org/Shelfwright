import CoreGraphics
import Foundation

/// EPUB to MOBI (Mobipocket 6), the format every Kindle reads from USB. Written from the PalmDOC and
/// MOBI header descriptions. The book gets an HTML contents page and a guide, its cover and details.
public enum MOBIWriter {
    static let recordSize = 4096

    public static func mobi(from book: EPUBBook, metadata override: BookMetadata? = nil, cover overrideCover: Data? = nil) throws -> Data {
        if let p = book.protection { throw EPUBError.protected(p) }
        let metadata = override ?? book.metadata
        var images: [Data] = []                 // recindex = position + 1
        var imageIndex: [String: Int] = [:]      // archive path -> recindex
        var linkTargets: [Int: (path: String, fragment: String?)] = [:]
        var docSegments: [(path: String, html: String)] = []
        var nextLink = 0

        func addImage(_ path: String) -> Int? {
            if let i = imageIndex[path] { return i }
            guard let data = try? book.archive.read(path), let prepared = prepareImage(data) else { return nil }
            images.append(prepared)
            imageIndex[path] = images.count
            return images.count
        }

        for item in book.readingOrder {
            guard let data = try? book.archive.read(item.path), let doc = try? XML.htmlDocument(data), let root = doc.rootElement(),
                  let body = root.descendants(named: "body").first else { continue }
            let base = BookPath.directory(of: item.path)
            // SVG cover pages: turn <svg><image href> into <img>.
            for svg in body.descendants(named: "svg") {
                if let image = svg.descendants(named: "image").first, let href = image.attr("href") {
                    let img = XMLElement(name: "img")
                    img.setAttributesWith(["src": href, "alt": ""])
                    svg.parent.flatMap { $0 as? XMLElement }?.replaceChild(at: svg.index, with: img)
                } else {
                    svg.detach()
                }
            }
            for tag in ["script", "style", "link", "object", "iframe", "video", "audio", "math"] {
                for e in body.descendants(named: tag) { e.detach() }
            }
            for img in body.descendants(named: "img") {
                guard let src = img.attr("src") else { img.detach(); continue }
                let path = BookPath.resolve(src, relativeTo: base).path
                if let n = addImage(path) {
                    img.removeAttribute(forName: "src")
                    img.addAttribute(XMLNode.attribute(withName: "recindex", stringValue: String(format: "%05d", n)) as! XMLNode)
                } else {
                    img.detach()
                }
            }
            for a in body.descendants(named: "a") {
                guard let href = a.attr("href") else { continue }
                if href.hasPrefix("http:") || href.hasPrefix("https:") || href.hasPrefix("mailto:") { continue }
                let target = BookPath.resolve(href, relativeTo: base)
                let token = nextLink
                nextLink += 1
                linkTargets[token] = (target.path.isEmpty ? item.path : target.path, target.fragment)
                a.removeAttribute(forName: "href")
                a.addAttribute(XMLNode.attribute(withName: "filepos", stringValue: linkToken(token)) as! XMLNode)
            }
            // Strip namespaced and presentational attributes MOBI readers trip over.
            for e in [body] + body.allDescendants {
                for attr in e.attributes ?? [] where (attr.name ?? "").contains(":") && attr.name != "xml:lang" {
                    e.removeAttribute(forName: attr.name ?? "")
                }
            }
            let html = (body.children ?? []).map { $0.xmlString(options: [.nodeCompactEmptyElement]) }.joined()
            docSegments.append((item.path, cleanup(html)))
        }

        // Contents page from the book's table of contents.
        var tocLinks = ""
        for (entry, depth) in book.toc.flatMap({ $0.flattened }) {
            let parts = entry.href.split(separator: "#", maxSplits: 1).map(String.init)
            let token = nextLink
            nextLink += 1
            linkTargets[token] = (parts.first ?? "", parts.count > 1 ? parts[1] : nil)
            let indent = depth > 0 ? " style=\"margin-left:\(depth * 2)em\"" : ""
            tocLinks += "<p\(indent)><a filepos=\(linkToken(token))>\(entry.title.xmlEscaped)</a></p>"
        }
        let tocToken = nextLink; nextLink += 1
        let startToken = nextLink; nextLink += 1
        let firstContent = docSegments.first(where: { !$0.html.contains("recindex") || $0.html.count > 2000 })?.path ?? docSegments.first?.path ?? ""
        linkTargets[startToken] = (firstContent, nil)

        var html = "<html><head><guide><reference type=\"toc\" title=\"Table of Contents\" filepos=\(linkToken(tocToken)) /><reference type=\"text\" title=\"Start\" filepos=\(linkToken(startToken)) /></guide></head><body>"
        var docStart: [String: Int] = [:]
        var docEnd: [String: Int] = [:]
        for (i, seg) in docSegments.enumerated() {
            if i > 0 { html += "<mbp:pagebreak/>" }
            docStart[seg.path] = html.utf8.count
            html += seg.html
            docEnd[seg.path] = html.utf8.count
        }
        html += "<mbp:pagebreak/>"
        let tocPosition = html.utf8.count
        html += "<a id=\"sw-contents\"></a><h2>Contents</h2>" + tocLinks
        html += "<mbp:pagebreak/></body></html>"

        // Resolve link tokens to byte positions (tokens and numbers have the same width).
        var bytes = [UInt8](html.utf8)
        func position(of target: (path: String, fragment: String?)) -> Int {
            guard let start = docStart[target.path] else { return docStart[firstContent] ?? 0 }
            guard let fragment = target.fragment, !fragment.isEmpty, let end = docEnd[target.path] else { return start }
            let needle = Array("id=\"\(fragment)\"".utf8)
            var i = start
            while i + needle.count <= end {
                if bytes[i] == needle[0], Array(bytes[i..<(i + needle.count)]) == needle {
                    var t = i
                    while t > start, bytes[t] != UInt8(ascii: "<") { t -= 1 }
                    return t
                }
                i += 1
            }
            return start
        }
        var positions: [Int: Int] = [:]
        for (token, target) in linkTargets { positions[token] = position(of: target) }
        positions[tocToken] = tocPosition
        let marker = Array("SW".utf8)
        var i = 0
        while i + 10 <= bytes.count {
            if bytes[i] == marker[0], bytes[i + 1] == marker[1], i >= 8, Array(bytes[(i - 8)..<i]) == Array("filepos=".utf8),
               let n = Int(String(decoding: bytes[(i + 2)..<(i + 10)], as: UTF8.self)) {
                let value = Array(String(format: "%010d", positions[n] ?? 0).utf8)
                bytes.replaceSubrange(i..<(i + 10), with: value)
                i += 10
                continue
            }
            i += 1
        }
        let text = Data(bytes)

        // Records: text (compressed, with the multibyte trailing byte), images, cover thumbnail, FLIS, FCIS, EOF.
        var records: [Data] = []
        var offset = 0
        while offset < text.count {
            let end = min(text.count, offset + recordSize)
            var chunk = text.slice(offset, end - offset)
            var overlap = 0
            while end + overlap < text.count, overlap < 3, (text.byte(end + overlap) & 0xC0) == 0x80 { overlap += 1 }
            var record = PalmDOC.compress(chunk)
            chunk = text.slice(end, overlap)
            record.append(chunk)
            record.append(UInt8(overlap))
            records.append(record)
            offset = end
        }
        let textRecordCount = records.count
        let firstImage = textRecordCount + 1
        let coverData = overrideCover ?? book.coverData()
        var coverOffset: Int?
        var thumbOffset: Int?
        if let coverData, let prepared = prepareImage(coverData) {
            if let existing = images.firstIndex(of: prepared) { coverOffset = existing } else {
                images.append(prepared)
                coverOffset = images.count - 1
            }
            if let thumb = ImageCodec.thumbnail(coverData, maxPixel: 330).flatMap({ ImageCodec.jpeg($0, quality: 0.8) }) {
                images.append(thumb)
                thumbOffset = images.count - 1
            }
        }
        records.append(contentsOf: images)
        let flisIndex = records.count + 1
        records.append(Data([0x46, 0x4C, 0x49, 0x53, 0, 0, 0, 8, 0, 0x41, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 1, 0, 3, 0, 0, 0, 3, 0, 0, 0, 1, 0xFF, 0xFF, 0xFF, 0xFF]))
        let fcisIndex = records.count + 1
        var fcis = Data([0x46, 0x43, 0x49, 0x53, 0, 0, 0, 0x14, 0, 0, 0, 0x10, 0, 0, 0, 1, 0, 0, 0, 0])
        fcis.appendBE(UInt32(text.count))
        fcis.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0x20, 0, 0, 0, 8, 0, 1, 0, 1, 0, 0, 0, 0])
        records.append(fcis)
        records.append(Data([0xE9, 0x8E, 0x0D, 0x0A]))

        let record0 = makeRecord0(metadata: metadata, textLength: text.count, textRecordCount: textRecordCount,
                                  firstImage: images.isEmpty ? flisIndex : firstImage, lastContent: images.isEmpty ? textRecordCount : firstImage + images.count - 1,
                                  flis: flisIndex, fcis: fcisIndex, coverOffset: coverOffset, thumbOffset: thumbOffset)
        return palmDatabase(name: metadata.title, records: [record0] + records)
    }

    static func linkToken(_ n: Int) -> String { String(format: "SW%08d", n) }

    static func cleanup(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"filepos="(SW\d{8})""#, with: "filepos=$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<a([^>]*)/>"#, with: "<a$1></a>", options: .regularExpression)
        s = s.replacingOccurrences(of: " xmlns=\"http://www.w3.org/1999/xhtml\"", with: "")
        s = s.replacingOccurrences(of: #"<(div|span|p|td)([^>]*)/>"#, with: "<$1$2></$1>", options: .regularExpression)
        return s
    }

    /// JPEG, GIF or PNG under 127 KB and 1200 px, as Kindles expect.
    static func prepareImage(_ data: Data) -> Data? {
        guard let ext = MediaType.imageExtension(for: data) else { return nil }
        if ["jpg", "gif", "png"].contains(ext), data.count < 127_000, let size = ImageSize.read(data), max(size.0, size.1) <= 1200 { return data }
        for (pixels, quality) in [(1200, 0.82), (1000, 0.75), (800, 0.7), (600, 0.65)] {
            if let image = ImageCodec.thumbnail(data, maxPixel: pixels), let jpeg = ImageCodec.jpeg(image, quality: quality), jpeg.count < 127_000 {
                return jpeg
            }
        }
        return nil
    }

    static func makeRecord0(metadata: BookMetadata, textLength: Int, textRecordCount: Int, firstImage: Int, lastContent: Int,
                            flis: Int, fcis: Int, coverOffset: Int?, thumbOffset: Int?) -> Data {
        var r = Data(count: 248)
        func u16(_ o: Int, _ v: Int) { r[o] = UInt8((v >> 8) & 0xFF); r[o + 1] = UInt8(v & 0xFF) }
        func u32(_ o: Int, _ v: UInt32) { for k in 0..<4 { r[o + k] = UInt8((v >> UInt32(24 - k * 8)) & 0xFF) } }
        u16(0, 2)                       // PalmDOC compression
        u32(4, UInt32(textLength))
        u16(8, textRecordCount)
        u16(10, recordSize)
        r.replaceSubrange(16..<20, with: Data("MOBI".utf8))
        u32(20, 232)
        u32(24, 2)                      // book
        u32(28, 65001)                  // UTF-8
        u32(32, UInt32.random(in: 1...UInt32.max))
        u32(36, 6)
        for o in stride(from: 40, to: 80, by: 4) { u32(o, 0xFFFF_FFFF) }
        u32(80, UInt32(firstImage))
        let title = Data(metadata.title.utf8)
        u32(88, UInt32(title.count))
        u32(92, localeCode(metadata.language))
        u32(104, 6)
        u32(108, UInt32(firstImage))
        u32(128, 0x50)                  // EXTH present
        u32(164, 0xFFFF_FFFF)
        u32(168, 0xFFFF_FFFF)           // no DRM
        u32(172, 0xFFFF_FFFF)
        u16(192, 1)
        u16(194, lastContent)
        u32(196, 1)
        u32(200, UInt32(fcis))
        u32(204, 1)
        u32(208, UInt32(flis))
        u32(212, 1)
        u32(224, 0xFFFF_FFFF)
        u32(232, 0xFFFF_FFFF)
        u32(236, 0xFFFF_FFFF)
        u16(242, 1)                     // trailing multibyte byte in every text record
        u32(244, 0xFFFF_FFFF)           // no NCX index

        var exth: [(Int, Data)] = []
        for a in metadata.authors { exth.append((EXTH.author, Data(a.utf8))) }
        if !metadata.publisher.isEmpty { exth.append((EXTH.publisher, Data(metadata.publisher.utf8))) }
        if !metadata.summary.isEmpty { exth.append((EXTH.description, Data(metadata.summary.utf8))) }
        if let isbn = metadata.isbn { exth.append((EXTH.isbn, Data(isbn.utf8))) }
        for t in metadata.tags { exth.append((EXTH.subject, Data(t.utf8))) }
        if !metadata.published.isEmpty { exth.append((EXTH.published, Data(metadata.published.utf8))) }
        if let asin = metadata.identifiers["asin"] { exth.append((EXTH.asin, Data(asin.utf8))) }
        exth.append((EXTH.cdeType, Data("EBOK".utf8)))
        exth.append((EXTH.updatedTitle, title))
        if !metadata.language.isEmpty { exth.append((EXTH.language, Data(metadata.language.utf8))) }
        func number(_ v: Int) -> Data { var d = Data(); d.appendBE(UInt32(v)); return d }
        if let coverOffset {
            exth.append((EXTH.coverOffset, number(coverOffset)))
            exth.append((EXTH.hasFakeCover, number(0)))
        }
        if let thumbOffset { exth.append((EXTH.thumbOffset, number(thumbOffset))) }
        var body = Data()
        for (type, data) in exth {
            body.appendBE(UInt32(type))
            body.appendBE(UInt32(data.count + 8))
            body.append(data)
        }
        var block = Data("EXTH".utf8)
        let padding = (4 - (body.count + 12) % 4) % 4
        block.appendBE(UInt32(body.count + 12))
        block.appendBE(UInt32(exth.count))
        block.append(body)
        block.append(Data(count: padding))
        r.append(block)
        u32(84, UInt32(r.count))
        r.append(title)
        r.append(Data(count: 4 - r.count % 4 + 4))
        return r
    }

    static func localeCode(_ language: String) -> UInt32 {
        let map: [String: UInt32] = ["en": 9, "de": 7, "fr": 12, "es": 10, "it": 16, "nl": 19, "pt": 22, "ru": 25, "ja": 17,
                                     "zh": 4, "ko": 18, "sv": 29, "nb": 20, "no": 20, "da": 6, "fi": 11, "pl": 21]
        return map[String(language.lowercased().prefix(2))] ?? 9
    }

    static func palmDatabase(name: String, records: [Data]) -> Data {
        var db = Data()
        var palmName = Data(name.replacingOccurrences(of: " ", with: "_").utf8.prefix(31))
        palmName.append(Data(count: 32 - palmName.count))
        db.append(palmName)
        db.appendBE(UInt16(0)); db.appendBE(UInt16(0))
        let now = UInt32(Date().timeIntervalSince1970)
        db.appendBE(now); db.appendBE(now); db.appendBE(UInt32(0))
        db.appendBE(UInt32(0)); db.appendBE(UInt32(0)); db.appendBE(UInt32(0))
        db.append(Data("BOOKMOBI".utf8))
        db.appendBE(UInt32(2 * records.count - 1))
        db.appendBE(UInt32(0))
        db.appendBE(UInt16(records.count))
        var offset = 78 + records.count * 8 + 2
        for (i, record) in records.enumerated() {
            db.appendBE(UInt32(offset))
            let uid = 2 * i
            db.append(contentsOf: [0, UInt8((uid >> 16) & 0xFF), UInt8((uid >> 8) & 0xFF), UInt8(uid & 0xFF)])
            offset += record.count
        }
        db.append(contentsOf: [0, 0])
        for record in records { db.append(record) }
        return db
    }
}

/// CBZ to PDF (one page per image), for readers such as Kindles that don't open comic archives.
public enum ComicToPDF {
    public static func pdf(from comic: ComicArchive, title: String) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { throw ZipError.corruptEntry("pdf") }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Shelfwright"]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { throw ZipError.corruptEntry("pdf") }
        for i in comic.pages.indices {
            guard let page = try? comic.page(i), let image = ImageCodec.thumbnail(page, maxPixel: 2400) else { continue }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let scale = 1000 / max(w, h)
            var media = CGRect(x: 0, y: 0, width: w * scale, height: h * scale)
            ctx.beginPage(mediaBox: &media)
            ctx.draw(image, in: media)
            ctx.endPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
