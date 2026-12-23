import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generated sample books for tests, the Debug fixture library and screenshots. Everything here is
/// made up (titles, authors, covers, text), so it can be redistributed and never touches real data.
public enum FixtureFactory {
    public struct Spec: Sendable {
        public var title: String
        public var author: String
        public var series: String = ""
        public var seriesIndex: Double? = nil
        public var language: String = "en"
        public var isbn: String? = nil
        public var tags: [String] = []
        public var publisher: String = ""
        public var year: Int = 1900
        public var summary: String = ""
        public var color: (Double, Double, Double) = (0.5, 0.2, 0.2)
        public var chapters: Int = 3

        public init(title: String, author: String) {
            self.title = title
            self.author = author
        }
    }

    // MARK: Names

    static let authors = [
        "Margaret Ashdown", "Tobias Fenwick", "Eleanor Vance", "Rafael Ortega", "Ingrid Solberg", "Hugh Marlowe",
        "Celia Hartigan", "Oskar Lindqvist", "Beatrix Penhallow", "Ambrose Kettle", "Nadia Petrova", "Silas Grieve",
        "Imogen Thorne", "Felix Arden", "Harriet Quill", "Jonah Blackwood", "Lucia Ferrante", "Edmund Rook",
        "Theodora Lark", "Matthias Krebs", "Philippa Dunmore", "Caspian Wells", "Rosalind Fairweather", "Anselm Brandt",
        "Winifred Sallow", "Gideon Ashby", "Clementine Rowe", "Bartholomew Finch", "Ottilie Marsh", "Leopold Vance",
    ]
    static let firstWords = ["The", "A", "Of", "Under the", "Beyond the", "After the", "Before the", "Letters from the", "Songs of the", "Notes on the"]
    static let nouns = ["Lantern", "Orchard", "Cartographer", "Harbour", "Winter Garden", "Glasshouse", "Clockmaker", "Salt Road",
                        "Lighthouse", "Archivist", "Ferryman", "Mapmaker", "Quiet Hour", "Long Shelf", "Copper Kettle", "North Window",
                        "Paper Moon", "Hollow Hill", "Bell Tower", "Sea Wall", "Weaver", "Bookbinder", "Marsh Road", "Last Train",
                        "Iron Gate", "Rook Tree", "Amber Room", "Fog Bank", "Tide Clock", "Mill Pond"]
    static let series = ["The Harbour Quartet", "Fenwick Mysteries", "The Glasshouse Cycle", "Chronicles of the Salt Road", "Lantern Tales"]
    static let tagPool = ["Fiction", "Mystery", "Historical", "Essays", "Poetry", "Adventure", "Romance", "Science", "Travel", "Philosophy", "Comics", "Short stories"]
    static let publishers = ["Fenwick & Rowe", "Lantern Press", "Quill House", "North Window Books", "Marsh Road Editions"]
    static let palette: [(Double, Double, Double)] = [
        (0.55, 0.18, 0.16), (0.16, 0.35, 0.33), (0.75, 0.53, 0.18), (0.17, 0.23, 0.33), (0.40, 0.27, 0.45),
        (0.28, 0.42, 0.25), (0.62, 0.36, 0.25), (0.12, 0.30, 0.45), (0.70, 0.66, 0.55), (0.45, 0.12, 0.25),
        (0.20, 0.20, 0.22), (0.83, 0.75, 0.55), (0.30, 0.48, 0.55), (0.58, 0.45, 0.30),
    ]

    /// A deterministic set of `count` distinct specs.
    public static func specs(count: Int, seed: Int = 7) -> [Spec] {
        var rng = SeededRandom(seed: UInt64(seed))
        var result: [Spec] = []
        var used = Set<String>()
        var seriesCounters: [String: Int] = [:]
        var i = 0
        while result.count < count {
            i += 1
            let base = "\(firstWords[rng.next(firstWords.count)]) \(nouns[rng.next(nouns.count)])"
                .replacingOccurrences(of: "Of ", with: "Of the ")
            var title = base
            if used.contains(title) { title = "\(base), Volume \(i % 9 + 2)" }
            if used.contains(title) { title = "\(base) \(i)" }
            used.insert(title)
            var spec = Spec(title: title, author: authors[rng.next(authors.count)])
            if rng.next(5) == 0 {
                let s = series[rng.next(series.count)]
                spec.series = s
                seriesCounters[s, default: 0] += 1
                spec.seriesIndex = Double(seriesCounters[s]!)
            }
            spec.tags = Array(Set((0..<(1 + rng.next(3))).map { _ in tagPool[rng.next(tagPool.count)] })).sorted()
            spec.year = 1820 + rng.next(180)
            spec.publisher = publishers[rng.next(publishers.count)]
            spec.color = palette[rng.next(palette.count)]
            spec.language = ["en", "en", "en", "en", "fr", "de"][rng.next(6)]
            if rng.next(3) > 0 { spec.isbn = makeISBN(rng.next(900_000_000) + 100_000_000) }
            spec.summary = rng.next(6) == 0 ? "" : "A made-up book for testing Shelfwright. \(spec.author) writes about the \(title.lowercased().replacingOccurrences(of: "the ", with: "")) over \(3 + rng.next(9)) chapters."
            result.append(spec)
        }
        return result
    }

    public static func makeISBN(_ n: Int) -> String {
        let core = "978" + String(format: "%09d", n)
        let digits = core.compactMap(\.wholeNumberValue)
        let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return core + String((10 - sum % 10) % 10)
    }

    // MARK: Files

    public static func epub(_ spec: Spec) throws -> Data {
        var m = BookMetadata(title: spec.title, authors: [spec.author], series: spec.series, seriesIndex: spec.seriesIndex,
                             publisher: spec.publisher, published: String(spec.year), language: spec.language,
                             summary: spec.summary, tags: spec.tags)
        if let isbn = spec.isbn { m.identifiers["isbn"] = isbn }
        var builder = EPUBBuilder(metadata: m)
        builder.cover = cover(spec)
        builder.resources = [.init(path: "styles/book.css", data: Data("body{font-family:serif;line-height:1.5;margin:0 5%}h1{text-align:center;font-weight:normal;margin:2em 0 1em}p{text-indent:1.5em;margin:0}p.first{text-indent:0}".utf8))]
        for c in 1...max(1, spec.chapters) {
            let paragraphs = (1...6).map { p in
                "<p\(p == 1 ? " class=\"first\"" : "")>\(sentence(spec, chapter: c, paragraph: p))</p>"
            }.joined()
            builder.documents.append(.init(
                path: "text/chapter\(c).xhtml",
                xhtml: EPUBBuilder.xhtml(title: "Chapter \(c)", body: "<h1 id=\"c\(c)\">Chapter \(c)</h1>\(paragraphs)", stylesheets: ["../styles/book.css"], language: spec.language),
                title: "Chapter \(c)"
            ))
        }
        return try builder.build()
    }

    static func sentence(_ spec: Spec, chapter: Int, paragraph: Int) -> String {
        let lines = [
            "The \(spec.title.lowercased().replacingOccurrences(of: "the ", with: "")) stood where the old road bent towards the water, and nobody in the village could remember a time before it.",
            "In the mornings the light came in low and amber across the shelves, and the dust moved in it like slow weather.",
            "She kept a ledger of every visitor, their names written small and careful, the dates in a column of their own.",
            "By the third winter the letters had stopped, though the lamp in the north window was still lit each evening at six.",
            "He said there were two kinds of maps: the ones that show you where you are, and the ones that show you where you might go.",
            "Somewhere below, the tide turned the stones over one by one, patient as a clock that had never been wound.",
        ]
        return lines[(chapter + paragraph) % lines.count] + " " + lines[(chapter * 3 + paragraph) % lines.count]
    }

    /// A typeset cover: a flat colour field, a rule, the title and author.
    public static func cover(_ spec: Spec, width: Int = 600, height: Int = 900) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let (r, g, b) = spec.color
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let light = (0.299 * r + 0.587 * g + 0.114 * b) < 0.55
        let ink = light ? CGColor(red: 0.97, green: 0.95, blue: 0.9, alpha: 1) : CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        ctx.setFillColor(ink)
        ctx.fill(CGRect(x: 60, y: height / 2 - 2, width: width - 120, height: 3))
        func draw(_ text: String, size: CGFloat, y: CGFloat, font: String) {
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            ]
            let frameSetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            let box = CGRect(x: 60, y: y, width: CGFloat(width - 120), height: size * 3.4)
            let frame = CTFramesetterCreateFrame(frameSetter, CFRange(location: 0, length: 0), CGPath(rect: box, transform: nil), nil)
            CTFrameDraw(frame, ctx)
        }
        draw(spec.title, size: 54, y: CGFloat(height) / 2 + 30, font: "Georgia")
        draw(spec.author, size: 30, y: CGFloat(height) / 2 - 140, font: "Georgia-Italic")
        let image = ctx.makeImage()!
        return ImageCodec.jpeg(image, quality: 0.86)!
    }

    public static func pdf(_ spec: Spec, pages: Int = 4) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 595)
        let info: [CFString: Any] = [kCGPDFContextTitle: spec.title, kCGPDFContextAuthor: spec.author, kCGPDFContextSubject: spec.summary,
                                     kCGPDFContextKeywords: spec.tags.joined(separator: ", ")]
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, info as CFDictionary)!
        for p in 0..<pages {
            ctx.beginPage(mediaBox: &box)
            if p == 0, let image = ImageCodec.thumbnail(cover(spec), maxPixel: 900) {
                ctx.draw(image, in: box)
            } else {
                let text = NSAttributedString(string: (1...5).map { sentence(spec, chapter: p, paragraph: $0) }.joined(separator: "\n\n"), attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Georgia" as CFString, 11, nil),
                ])
                let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(location: 0, length: 0),
                                                     CGPath(rect: box.insetBy(dx: 48, dy: 60), transform: nil), nil)
                CTFrameDraw(frame, ctx)
            }
            ctx.endPage()
        }
        ctx.closePDF()
        return data as Data
    }

    public static func cbz(_ spec: Spec, pages: Int = 6) throws -> Data {
        var writer = ZipWriter()
        try writer.add("ComicInfo.xml", string: """
        <?xml version="1.0"?><ComicInfo><Title>\(spec.title.xmlEscaped)</Title><Series>\(spec.series.xmlEscaped)</Series><Number>\(spec.seriesIndex.map { EPUBWriter.formatIndex($0) } ?? "")</Number><Writer>\(spec.author.xmlEscaped)</Writer><Publisher>\(spec.publisher.xmlEscaped)</Publisher><Year>\(spec.year)</Year><Genre>Comics</Genre><LanguageISO>\(spec.language)</LanguageISO><Summary>\(spec.summary.xmlEscaped)</Summary></ComicInfo>
        """)
        try writer.add("page001.jpg", data: cover(spec, width: 800, height: 1200), compress: false)
        for p in 2...max(2, pages) {
            var page = spec
            page.color = palette[(p * 5) % palette.count]
            page.title = "Page \(p)"
            try writer.add(String(format: "page%03d.jpg", p), data: cover(page, width: 800, height: 1200), compress: false)
        }
        return writer.finish()
    }

    // MARK: Folders and libraries

    public struct MixedFolderSummary: Sendable {
        public var total: Int
        public var uniqueBooks: Int
        public var exactCopies: Int
        public var sameWorkVariants: Int
    }

    /// A folder of `count` books: synthetic EPUBs, PDFs and comics, any real fixtures given, exact
    /// copies (identical files) and same-work variants (same title and author, different file).
    @discardableResult
    public static func mixedFolder(at folder: URL, count: Int = 500, realBooks: [URL] = []) throws -> MixedFolderSummary {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let copies = max(1, count / 60), variants = max(1, count / 160)
        let pdfs = count / 25, comics = count / 25
        let epubs = count - copies - variants - pdfs - comics - realBooks.count
        let all = specs(count: epubs + pdfs + comics)
        var written: [URL] = []
        for (i, spec) in all.enumerated() {
            let sub = folder.appendingPathComponent(String(format: "Batch %02d", i / 50), isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            let name = "\(spec.author) - \(spec.title)".safeFileName
            let url: URL
            if i < epubs {
                url = sub.appendingPathComponent("\(name).epub")
                try epub(spec).write(to: url)
            } else if i < epubs + pdfs {
                url = sub.appendingPathComponent("\(name).pdf")
                try pdf(spec).write(to: url)
            } else {
                var comic = spec
                comic.tags = ["Comics"]
                url = sub.appendingPathComponent("\(name).cbz")
                try cbz(comic).write(to: url)
            }
            written.append(url)
        }
        let realFolder = folder.appendingPathComponent("Gutenberg", isDirectory: true)
        try fm.createDirectory(at: realFolder, withIntermediateDirectories: true)
        for url in realBooks {
            try fm.copyItem(at: url, to: realFolder.appendingPathComponent(url.lastPathComponent))
        }
        let dupes = folder.appendingPathComponent("Copies", isDirectory: true)
        try fm.createDirectory(at: dupes, withIntermediateDirectories: true)
        for i in 0..<copies {
            let source = written[i * 7 % max(1, epubs)]
            try fm.copyItem(at: source, to: dupes.appendingPathComponent("copy \(i + 1) of \(source.lastPathComponent)"))
        }
        for i in 0..<variants {
            var spec = all[(i * 11 + 3) % max(1, epubs)]
            spec.chapters = 2
            spec.isbn = nil
            spec.color = palette[(i + 3) % palette.count]
            try epub(spec).write(to: dupes.appendingPathComponent("\(spec.title.safeFileName) (another edition).epub"))
        }
        return MixedFolderSummary(total: written.count + realBooks.count + copies + variants, uniqueBooks: written.count + realBooks.count,
                                  exactCopies: copies, sameWorkVariants: variants)
    }

    /// A small calibre-style library (metadata.db plus Author/Title (id)/ folders) for import tests.
    public static func calibreLibrary(at folder: URL, books count: Int = 12) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let db = try SQLite(path: folder.appendingPathComponent("metadata.db").path)
        try db.execute("""
        CREATE TABLE books(id INTEGER PRIMARY KEY, title TEXT, sort TEXT, timestamp TEXT, pubdate TEXT, series_index REAL, author_sort TEXT, isbn TEXT, lccn TEXT, path TEXT, flags INTEGER, uuid TEXT, has_cover BOOL, last_modified TEXT);
        CREATE TABLE authors(id INTEGER PRIMARY KEY, name TEXT, sort TEXT, link TEXT);
        CREATE TABLE books_authors_link(id INTEGER PRIMARY KEY, book INTEGER, author INTEGER);
        CREATE TABLE tags(id INTEGER PRIMARY KEY, name TEXT);
        CREATE TABLE books_tags_link(id INTEGER PRIMARY KEY, book INTEGER, tag INTEGER);
        CREATE TABLE series(id INTEGER PRIMARY KEY, name TEXT, sort TEXT);
        CREATE TABLE books_series_link(id INTEGER PRIMARY KEY, book INTEGER, series INTEGER);
        CREATE TABLE publishers(id INTEGER PRIMARY KEY, name TEXT, sort TEXT);
        CREATE TABLE books_publishers_link(id INTEGER PRIMARY KEY, book INTEGER, publisher INTEGER);
        CREATE TABLE languages(id INTEGER PRIMARY KEY, lang_code TEXT);
        CREATE TABLE books_languages_link(id INTEGER PRIMARY KEY, book INTEGER, lang_code INTEGER, item_order INTEGER);
        CREATE TABLE ratings(id INTEGER PRIMARY KEY, rating INTEGER);
        CREATE TABLE books_ratings_link(id INTEGER PRIMARY KEY, book INTEGER, rating INTEGER);
        CREATE TABLE comments(id INTEGER PRIMARY KEY, book INTEGER, text TEXT);
        CREATE TABLE identifiers(id INTEGER PRIMARY KEY, book INTEGER, type TEXT, val TEXT);
        CREATE TABLE data(id INTEGER PRIMARY KEY, book INTEGER, format TEXT, uncompressed_size INTEGER, name TEXT);
        INSERT INTO languages(id, lang_code) VALUES(1, 'eng');
        INSERT INTO ratings(id, rating) VALUES(1, 8);
        """)
        let list = specs(count: count, seed: 99)
        var authorIDs: [String: Int64] = [:]
        for (i, spec) in list.enumerated() {
            let id = Int64(i + 1)
            let authorFolder = AuthorName.display(spec.author)
            let path = "\(authorFolder)/\(spec.title) (\(id))"
            let bookFolder = folder.appendingPathComponent(path, isDirectory: true)
            try fm.createDirectory(at: bookFolder, withIntermediateDirectories: true)
            let fileName = "\(spec.title) - \(spec.author)".safeFileName
            // The file inside says one thing; calibre's database (which wins) says a slightly edited title.
            try epub(spec).write(to: bookFolder.appendingPathComponent("\(fileName).epub"))
            try cover(spec).write(to: bookFolder.appendingPathComponent("cover.jpg"))
            try db.run("INSERT INTO books(id, title, sort, timestamp, pubdate, series_index, author_sort, path, uuid, has_cover) VALUES(?,?,?,?,?,?,?,?,?,1)", [
                .int(id), .text(spec.title + " (calibre edition)"), .text(spec.title), .text("2024-03-0\(i % 9 + 1) 10:00:00+00:00"),
                .text("\(spec.year)-01-01 00:00:00+00:00"), .double(spec.seriesIndex ?? 1), .text(AuthorName.sortKey(spec.author)),
                .text(path), .text(UUID().uuidString),
            ])
            let authorID = authorIDs[spec.author] ?? {
                let next = Int64(authorIDs.count + 1)
                authorIDs[spec.author] = next
                _ = try? db.run("INSERT INTO authors(id, name, sort) VALUES(?,?,?)", [.int(next), .text(spec.author), .text(AuthorName.sortKey(spec.author))])
                return next
            }()
            try db.run("INSERT INTO books_authors_link(book, author) VALUES(?,?)", [.int(id), .int(authorID)])
            try db.run("INSERT INTO data(book, format, uncompressed_size, name) VALUES(?,?,?,?)", [.int(id), .text("EPUB"), .int(1000), .text(fileName)])
            try db.run("INSERT INTO books_languages_link(book, lang_code, item_order) VALUES(?,1,0)", [.int(id)])
            try db.run("INSERT INTO comments(book, text) VALUES(?,?)", [.int(id), .text("<p>From calibre: \(spec.summary.xmlEscaped)</p>")])
            if i % 3 == 0 { try db.run("INSERT INTO books_ratings_link(book, rating) VALUES(?,1)", [.int(id)]) }
            if let isbn = spec.isbn { try db.run("INSERT INTO identifiers(book, type, val) VALUES(?,?,?)", [.int(id), .text("isbn"), .text(isbn)]) }
            for tag in spec.tags {
                var tagID: Int64 = 0
                try db.query("SELECT id FROM tags WHERE name=?", [.text(tag)]) { tagID = Int64($0.int(0)) }
                if tagID == 0 { tagID = try db.run("INSERT INTO tags(name) VALUES(?)", [.text(tag)]) }
                try db.run("INSERT INTO books_tags_link(book, tag) VALUES(?,?)", [.int(id), .int(tagID)])
            }
            if !spec.series.isEmpty {
                var seriesID: Int64 = 0
                try db.query("SELECT id FROM series WHERE name=?", [.text(spec.series)]) { seriesID = Int64($0.int(0)) }
                if seriesID == 0 { seriesID = try db.run("INSERT INTO series(name, sort) VALUES(?,?)", [.text(spec.series), .text(spec.series)]) }
                try db.run("INSERT INTO books_series_link(book, series) VALUES(?,?)", [.int(id), .int(seriesID)])
            }
        }
        try db.execute("PRAGMA journal_mode=DELETE")
    }

    /// Folders laid out like a Kobo and a Kindle disk (for send-to-device tests and disk images).
    public static func readerLayout(_ kind: ReaderKind, at root: URL) throws {
        let fm = FileManager.default
        switch kind {
        case .kobo:
            try fm.createDirectory(at: root.appendingPathComponent(".kobo"), withIntermediateDirectories: true)
            try Data("N418,4.38.21908,4.38.21908,4.38.21908,4.38.21908,00000000-0000-0000-0000-000000000390".utf8)
                .write(to: root.appendingPathComponent(".kobo/version"))
        case .kindle:
            try fm.createDirectory(at: root.appendingPathComponent("documents"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("system"), withIntermediateDirectories: true)
            try Data("Kindle 5.16.2".utf8).write(to: root.appendingPathComponent("system/version.txt"))
        case .pocketbook:
            try fm.createDirectory(at: root.appendingPathComponent("system/config"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("Books"), withIntermediateDirectories: true)
        case .other:
            try fm.createDirectory(at: root.appendingPathComponent("Books"), withIntermediateDirectories: true)
        }
    }

    /// An EPUB laid out like an Adobe-protected book, and a MOBI marked as encrypted.
    public static func protectedSamples(at folder: URL, mobiSource: URL? = nil) throws {
        var spec = Spec(title: "A Locked Book", author: "Harriet Quill")
        spec.color = (0.2, 0.2, 0.22)
        let base = try ZipArchive(data: epub(spec))
        var writer = ZipWriter()
        for e in base.entries { try writer.add(e.path, data: base.read(e), compress: e.path != "mimetype") }
        try writer.add("META-INF/rights.xml", string: "<adept:rights xmlns:adept=\"http://ns.adobe.com/adept\"><adept:licenseToken/></adept:rights>")
        try writer.add("META-INF/encryption.xml", string: "<encryption xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"http://www.w3.org/2001/04/xmlenc#aes128-cbc\"/><enc:CipherData><enc:CipherReference URI=\"OEBPS/text/chapter1.xhtml\"/></enc:CipherData></enc:EncryptedData></encryption>")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writer.finish().write(to: folder.appendingPathComponent("Harriet Quill - A Locked Book.epub"))
        if let mobiSource {
            var data = try Data(contentsOf: mobiSource)
            let r0 = Int(data.u32be(78))
            data[r0 + 13] = 2
            try data.write(to: folder.appendingPathComponent("Locked Kindle Book.mobi"))
        }
    }
}

/// A small deterministic random generator (SplitMix64) so fixtures are the same every run.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(_ upper: Int) -> Int { Int(nextUInt() % UInt64(max(1, upper))) }
}
