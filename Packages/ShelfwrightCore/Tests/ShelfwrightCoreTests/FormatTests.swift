import Foundation
import Testing
@testable import ShelfwrightCore

enum Fixture {
    static func url(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shelfwright-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@Suite("ZIP")
struct ZipTests {
    @Test func roundTrip() throws {
        var writer = ZipWriter()
        try writer.add("mimetype", data: Data("application/epub+zip".utf8), compress: false)
        let big = Data(String(repeating: "Shelfwright keeps books in order. ", count: 500).utf8)
        try writer.add("OEBPS/text.xhtml", data: big)
        try writer.add("empty.txt", data: Data())
        let archive = try ZipArchive(data: writer.finish())
        #expect(archive.entries.map(\.path) == ["mimetype", "OEBPS/text.xhtml", "empty.txt"])
        #expect(archive.entries[0].method == 0)
        #expect(archive.entries[1].method == 8)
        #expect(try archive.read("OEBPS/text.xhtml") == big)
        #expect(try archive.read("empty.txt").isEmpty)
        #expect(CRC32.checksum(big) == archive.entries[1].crc32)
    }

    @Test func readsRealEPUB() throws {
        let archive = try ZipArchive(url: Fixture.url("alice.epub"))
        #expect(archive.entries.first?.path == "mimetype")
        let mimetype = try archive.readString("mimetype")
        #expect(mimetype == "application/epub+zip")
        #expect(archive.entries.count == 24)
    }

    @Test func crcKnownValue() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
    }
}

@Suite("EPUB")
struct EPUBTests {
    @Test func readsMetadataCoverAndContents() throws {
        let book = try EPUBBook(url: Fixture.url("alice.epub"))
        #expect(book.metadata.title.contains("Alice"))
        #expect(book.metadata.authors.contains { $0.contains("Carroll") })
        #expect(book.metadata.language == "en")
        #expect(book.protection == nil)
        #expect(book.coverPath != nil)
        #expect(book.coverData().flatMap(MediaType.imageExtension) == "jpg")
        #expect(book.readingOrder.count >= 14)
        #expect(book.toc.count >= 12)
        #expect(book.toc.allSatisfy { !$0.href.isEmpty })
    }

    @Test(arguments: ["alice.epub", "yellow-wallpaper.epub", "modest-proposal.epub", "lamplighter.epub"])
    func everyFixtureOpens(_ name: String) throws {
        let book = try EPUBBook(url: Fixture.url(name))
        #expect(!book.metadata.title.isEmpty)
        #expect(!book.metadata.authors.isEmpty)
        #expect(!book.readingOrder.isEmpty)
        for item in book.readingOrder { #expect(book.archive.contains(item.path)) }
    }

    @Test func writeBackRoundTrip() throws {
        let book = try EPUBBook(url: Fixture.url("lamplighter.epub"))
        var m = book.metadata
        m.title = "The Lamplighter's Almanac"
        m.subtitle = "A Test Edition"
        m.authors = ["Marian Holt", "Ada Wren"]
        m.series = "Shelfwright Fixtures"
        m.seriesIndex = 3
        m.tags = ["Fiction", "Novella"]
        m.rating = 4
        m.publisher = "Fixture Press"
        m.published = "1915"
        m.identifiers["isbn"] = "9780000000002"
        m.summary = "A lamplighter keeps a record of his street."
        let data = try EPUBWriter.rewrite(book, metadata: m)
        let reopened = try EPUBBook(archive: ZipArchive(data: data))
        #expect(reopened.metadata.title == "The Lamplighter's Almanac")
        #expect(reopened.metadata.subtitle == "A Test Edition")
        #expect(reopened.metadata.authors == ["Marian Holt", "Ada Wren"])
        #expect(reopened.metadata.series == "Shelfwright Fixtures")
        #expect(reopened.metadata.seriesIndex == 3)
        #expect(reopened.metadata.tags == ["Fiction", "Novella"])
        #expect(reopened.metadata.rating == 4)
        #expect(reopened.metadata.publisher == "Fixture Press")
        #expect(reopened.metadata.published == "1915")
        #expect(reopened.metadata.isbn == "9780000000002")
        #expect(reopened.metadata.summary == "A lamplighter keeps a record of his street.")
        // Contents, spine and cover survive.
        #expect(reopened.readingOrder.count == book.readingOrder.count)
        #expect(reopened.coverData() == book.coverData())
        #expect(reopened.uniqueIdentifierID == book.uniqueIdentifierID)
        #expect(reopened.archive.entries.first?.path == "mimetype")
        #expect(reopened.archive.entries.first?.method == 0)
    }

    @Test func writeBackReplacesCover() throws {
        let book = try EPUBBook(url: Fixture.url("yellow-wallpaper.epub"))
        let png = TestImages.png(width: 60, height: 90)
        let data = try EPUBWriter.rewrite(book, metadata: book.metadata, cover: png)
        let reopened = try EPUBBook(archive: ZipArchive(data: data))
        #expect(reopened.coverData() == png)
    }

    @Test func builderProducesValidBook() throws {
        var builder = EPUBBuilder(metadata: BookMetadata(title: "Built", authors: ["Ada Writer"], language: "en"))
        builder.cover = TestImages.png(width: 40, height: 60)
        builder.documents = [
            .init(path: "text/one.xhtml", xhtml: EPUBBuilder.xhtml(title: "One", body: "<h1>One</h1><p>First.</p>"), title: "One"),
            .init(path: "text/two.xhtml", xhtml: EPUBBuilder.xhtml(title: "Two", body: "<h1>Two</h1><p>Second.</p>"), title: "Two"),
        ]
        let book = try EPUBBook(archive: ZipArchive(data: builder.build()))
        #expect(book.metadata.title == "Built")
        #expect(book.metadata.authors == ["Ada Writer"])
        #expect(book.readingOrder.count == 3)
        #expect(book.toc.map(\.title) == ["One", "Two"])
        #expect(book.coverPath == "OEBPS/images/cover.png")
    }

    @Test func detectsAdobeDRM() throws {
        let data = try TestBooks.drmEPUB()
        let book = try EPUBBook(archive: ZipArchive(data: data))
        #expect(book.protection == .adobeAdept)
    }

    @Test func fontObfuscationIsNotDRM() throws {
        var writer = ZipWriter()
        let source = try ZipArchive(url: Fixture.url("alice.epub"))
        for e in source.entries { try writer.add(e.path, data: source.read(e), compress: e.path != "mimetype") }
        try writer.add("META-INF/encryption.xml", string: """
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
        <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
        <enc:CipherData><enc:CipherReference URI="OEBPS/font.otf"/></enc:CipherData></enc:EncryptedData></encryption>
        """)
        let book = try EPUBBook(archive: ZipArchive(data: writer.finish()))
        #expect(book.protection == nil)
    }
}

@Suite("MOBI and KF8")
struct MOBITests {
    @Test func readsMOBI6() throws {
        let file = try MOBIFile(url: Fixture.url("alice.mobi"))
        #expect(file.mobi6 != nil)
        #expect(file.kf8 == nil)
        #expect(!file.isProtected)
        let m = file.metadata
        #expect(m.title.contains("Alice"))
        #expect(m.authors.contains { $0.contains("Carroll") })
        #expect(m.language.hasPrefix("en"))
        #expect(file.coverData().flatMap(MediaType.imageExtension) == "jpg")
        let text = String(decoding: try file.text(file.mobi6!), as: UTF8.self)
        #expect(text.contains("Rabbit"))
        #expect(text.contains("mbp:pagebreak"))
    }

    @Test func readsKF8() throws {
        let file = try MOBIFile(url: Fixture.url("alice.azw3"))
        #expect(file.kf8 != nil)
        #expect(file.metadata.title.contains("Alice"))
        #expect(file.coverData() != nil)
    }

    @Test(arguments: ["alice.mobi", "yellow-wallpaper.mobi"])
    func convertsMOBI6ToEPUB(_ name: String) throws {
        let source = try MOBIFile(url: Fixture.url(name))
        let book = try EPUBBook(archive: ZipArchive(data: MOBIConverter.epub(from: source)))
        #expect(book.metadata.title == source.metadata.title)
        #expect(book.metadata.authors == source.metadata.authors)
        #expect(book.coverData() == source.coverData())
        #expect(book.readingOrder.count > 2)
        #expect(!book.toc.isEmpty)
        // Every contents link points at a document that exists and the anchor is in it.
        for entry in book.toc.flatMap({ $0.flattened.map(\.entry) }) {
            let parts = entry.href.split(separator: "#", maxSplits: 1).map(String.init)
            let doc = try book.archive.readString(parts[0])
            if parts.count > 1 { #expect(doc.contains("id=\"\(parts[1])\""), "missing anchor \(entry.href)") }
        }
        // Every content document is well-formed XML.
        for item in book.readingOrder {
            _ = try XMLDocument(data: book.archive.read(item.path), options: [])
        }
        let all = try book.readingOrder.map { try book.archive.readString($0.path) }.joined()
        #expect(all.contains(name.hasPrefix("alice") ? "White Rabbit" : "wallpaper"))
    }

    @Test(arguments: ["alice.azw3", "modest-proposal.azw3"])
    func convertsKF8ToEPUB(_ name: String) throws {
        let source = try MOBIFile(url: Fixture.url(name))
        let book = try EPUBBook(archive: ZipArchive(data: MOBIConverter.epub(from: source)))
        #expect(book.metadata.title == source.metadata.title)
        #expect(book.coverData() == source.coverData())
        #expect(!book.readingOrder.isEmpty)
        #expect(!book.toc.isEmpty)
        for item in book.readingOrder {
            let data = try book.archive.read(item.path)
            _ = try XMLDocument(data: data, options: [])
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("kindle:"), "unresolved kindle link in \(item.path)")
        }
        for entry in book.toc.flatMap({ $0.flattened.map(\.entry) }) {
            let parts = entry.href.split(separator: "#", maxSplits: 1).map(String.init)
            #expect(book.archive.contains(parts[0]), "missing \(parts[0])")
            if parts.count > 1 {
                let doc = try book.archive.readString(parts[0])
                #expect(doc.contains("id=\"\(parts[1])\""), "missing anchor \(entry.href)")
            }
        }
        // Stylesheets came across.
        #expect(book.manifest.contains { $0.mediaType == "text/css" })
    }

    @Test func detectsKindleDRM() throws {
        var data = try Data(contentsOf: Fixture.url("yellow-wallpaper.mobi"))
        let r0 = Int(data.u32be(78))
        data[r0 + 13] = 2 // encryption type 2 (Mobipocket DRM)
        let file = try MOBIFile(data: data)
        #expect(file.isProtected)
        #expect(throws: MOBIError.protected) { try MOBIConverter.epub(from: file) }
    }

    @Test func palmDOCRoundTrip() {
        let text = Data(String(repeating: "It was the best of times, it was the worst of times. ", count: 80).utf8)
        let compressed = PalmDOC.compress(text)
        #expect(compressed.count < text.count)
        #expect(PalmDOC.decompress(compressed) == text)
        let binary = Data((0..<600).map { UInt8(($0 * 37) % 256) })
        #expect(PalmDOC.decompress(PalmDOC.compress(binary)) == binary)
    }

    @Test func base32() {
        #expect(Base32.decode("0001") == 1)
        #expect(Base32.decode("000V") == 31)
        #expect(Base32.decode("0010") == 32)
    }
}

@Suite("Identifiers")
struct IdentifierTests {
    @Test func isbn() {
        #expect(ISBN.normalize("978-0-14-044934-1") == "9780140449341")
        #expect(ISBN.normalize("0-14-044934-5") == "0140449345")
        #expect(ISBN.normalize("0-14-044934-0") == nil)
        #expect(ISBN.normalize("urn:isbn:9780140449341") == "9780140449341")
        #expect(ISBN.normalize("9780140449342") == nil)
        #expect(ISBN.to13("0306406152") == "9780306406157")
    }

    @Test func authorNames() {
        #expect(AuthorName.sortKey("Jane Austen") == "Austen, Jane")
        #expect(AuthorName.sortKey("Martin Luther King Jr.") == "King, Martin Luther Jr.")
        #expect(AuthorName.display("Austen, Jane") == "Jane Austen")
        #expect(AuthorName.surname("Lewis Carroll") == "Carroll")
    }
}
