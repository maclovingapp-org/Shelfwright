import Foundation
import Testing
@testable import ShelfwrightCore
import ShelfwrightRender
import PDFKit

func makeStore() throws -> (LibraryStore, URL) {
    let root = Fixture.temporaryDirectory()
    let locations = LibraryLocations(libraryFolder: root.appendingPathComponent("Library"),
                                     supportFolder: root.appendingPathComponent("Support"),
                                     cacheFolder: root.appendingPathComponent("Cache"))
    return (try LibraryStore(locations: locations), root)
}

@Suite("Library", .serialized)
struct LibraryTests {
    @Test func importMixedFolderOf500() async throws {
        let (store, root) = try makeStore()
        let folder = root.appendingPathComponent("Incoming")
        let real = ["alice.epub", "yellow-wallpaper.epub", "modest-proposal.epub", "lamplighter.epub",
                    "alice.mobi", "yellow-wallpaper.mobi", "alice.azw3", "modest-proposal.azw3"].map(Fixture.url)
        let summary = try FixtureFactory.mixedFolder(at: folder, count: 500, realBooks: real)
        #expect(summary.total == 500)

        let start = Date()
        let result = await Importer(store: store, mode: .copy).run([folder])
        let seconds = Date().timeIntervalSince(start)
        #expect(result.failed.isEmpty, "\(result.failed.map(\.reason))")
        #expect(result.added.count == 500 - summary.exactCopies)
        #expect(result.duplicates.count == summary.exactCopies)
        // 1,000 books a minute means 500 in 30 s; leave headroom for a loaded machine.
        #expect(seconds < 30, "import took \(seconds) s")
        print("Imported 500 books in \(String(format: "%.1f", seconds)) s")

        let books = await store.allBooks()
        // Details and covers are right.
        let alice = try #require(books.first { $0.metadata.title.contains("Alice") && $0.formats == [.epub] })
        #expect(alice.metadata.authors.contains { $0.contains("Carroll") })
        #expect(alice.hasCover)
        let swiftAZW3 = try #require(books.first { $0.formats == [.azw3] && $0.metadata.title.contains("Modest Proposal") })
        #expect(swiftAZW3.hasCover)
        #expect(books.filter { $0.formats == [.pdf] }.count == 20)
        #expect(books.filter { $0.formats == [.cbz] }.count == 20)
        #expect(books.filter(\.hasCover).count == books.count)
        for book in books.prefix(50) {
            #expect(FileManager.default.fileExists(atPath: store.url(for: book.files[0]).path))
            #expect(FileManager.default.fileExists(atPath: store.locations.coverURL(book.uuid).path))
        }
        // Organised by author and title.
        let file = alice.files[0]
        #expect(file.isManaged)
        #expect(file.path.hasPrefix("Carroll, Lewis/"))

        // Duplicates: same-work variants and same-title books across formats.
        let groups = DuplicateFinder.find(books)
        #expect(groups.filter { $0.reason == .sameTitleAndAuthor }.count >= summary.sameWorkVariants)

        // Search answers in well under 100 ms.
        let index = SearchIndex(books)
        let t0 = Date()
        let hits = index.search(SearchQuery("author:carroll"))
        let elapsed = Date().timeIntervalSince(t0)
        #expect(hits.count >= 3)
        #expect(elapsed < 0.1)
    }

    @Test func importModesAndDuplicates() async throws {
        let (store, root) = try makeStore()
        let source = root.appendingPathComponent("loose.epub")
        try FileManager.default.copyItem(at: Fixture.url("yellow-wallpaper.epub"), to: source)
        let first = await Importer(store: store, mode: .inPlace).run([source])
        #expect(first.added.count == 1)
        let book = first.added[0]
        #expect(!book.files[0].isManaged)
        #expect(book.files[0].path == source.path)
        // Same file again is a duplicate, not a second book.
        let second = await Importer(store: store, mode: .copy).run([source])
        #expect(second.added.isEmpty)
        #expect(second.duplicates.count == 1)
        #expect(await store.count == 1)
    }

    @Test func protectedBooksAreCataloguedButFlagged() async throws {
        let (store, root) = try makeStore()
        let folder = root.appendingPathComponent("Locked")
        try FixtureFactory.protectedSamples(at: folder, mobiSource: Fixture.url("yellow-wallpaper.mobi"))
        let result = await Importer(store: store, mode: .copy).run([folder])
        #expect(result.added.count == 2)
        #expect(result.protected.count == 2)
        let kinds = Set(result.protected.compactMap(\.protection))
        #expect(kinds == [.adobeAdept, .kindle])
        // Conversions refuse them.
        let epub = try #require(result.added.first { $0.formats == [.epub] })
        #expect(throws: (any Error).self) {
            _ = try Converter.convert(store.url(for: epub.files[0]), from: .epub, to: .mobi, metadata: epub.metadata, cover: nil)
        }
    }

    @Test func editOneAndManyThenWriteBack() async throws {
        let (store, root) = try makeStore()
        let folder = root.appendingPathComponent("Fifty")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, spec) in FixtureFactory.specs(count: 50, seed: 3).enumerated() {
            try FixtureFactory.epub(spec).write(to: folder.appendingPathComponent("book\(i).epub"))
        }
        let books = await Importer(store: store, mode: .copy).run([folder]).added
        #expect(books.count == 50)

        // One book.
        var one = books[0].metadata
        one.title = "Edited Title"
        one.authors = ["New Author"]
        let updated = try await store.update([books[0].id: one])[0]
        #expect(updated.metadata.title == "Edited Title")
        #expect(updated.files[0].path.hasPrefix("Author, New/Edited Title/"))
        #expect(FileManager.default.fileExists(atPath: store.url(for: updated.files[0]).path))

        // Fifty at once.
        var changes: [BookID: BookMetadata] = [:]
        for b in books {
            var m = (await store.book(b.id))!.metadata
            m.tags.append("Batch edited")
            m.series = "Fifty Test"
            changes[b.id] = m
        }
        let batch = try await store.update(changes)
        #expect(batch.count == 50)
        #expect(batch.allSatisfy { $0.metadata.tags.contains("Batch edited") && $0.metadata.series == "Fifty Test" })

        // Write back into the files, keeping originals until confirmed.
        for b in books {
            let written = try await store.writeDetailsToEPUB(b.id)
            #expect(written.hasPendingOriginal)
        }
        let check = (await store.book(books[0].id))!
        let reopened = try EPUBBook(url: store.url(for: check.files[0]))
        #expect(reopened.metadata.title == "Edited Title")
        #expect(reopened.metadata.authors == ["New Author"])
        #expect(reopened.metadata.tags.contains("Batch edited"))
        #expect(reopened.metadata.series == "Fifty Test")
        let originalsBefore = try FileManager.default.contentsOfDirectory(atPath: store.locations.originals.path)
        #expect(originalsBefore.count == 50)

        // Restore one, confirm the rest.
        let restored = try await store.restoreOriginal(books[1].id)
        #expect(!restored.hasPendingOriginal)
        let original = try EPUBBook(url: store.url(for: restored.files[0]))
        #expect(!original.metadata.tags.contains("Batch edited"))
        for b in books.dropFirst(2) { _ = try await store.confirmWrittenDetails(b.id) }
        _ = try await store.confirmWrittenDetails(books[0].id)
        let originalsAfter = try FileManager.default.contentsOfDirectory(atPath: store.locations.originals.path)
        #expect(originalsAfter.isEmpty)
    }

    @Test func persistenceAcrossReopen() async throws {
        let (store, root) = try makeStore()
        let added = await Importer(store: store, mode: .copy).run([Fixture.url("alice.epub")]).added[0]
        _ = try await store.saveReadingLocation(ReadingLocation(spineIndex: 3, characterOffset: 1200, progress: 0.25), for: added.id)
        let highlight = try await store.addAnnotation(Annotation(bookID: added.id, kind: .highlight, spineIndex: 3, start: 10, end: 40, text: "Down the Rabbit-Hole", note: "Start"))
        let collection = try await store.createCollection("Favourites", bookIDs: [added.id])
        _ = try await store.saveSearch(name: "Carroll", query: "author:carroll")
        _ = collection

        let reopened = try LibraryStore(locations: store.locations)
        _ = root
        #expect(await reopened.count == 1)
        #expect(await reopened.readingLocation(added.id)?.characterOffset == 1200)
        #expect(await reopened.annotations(for: added.id).first?.id == highlight.id)
        #expect(await reopened.collections().first?.bookIDs == [added.id])
        #expect(await reopened.savedSearches().first?.query == "author:carroll")
        #expect(await reopened.book(added.id)?.progress == 0.25)
    }

    @Test func calibreImportReadsDatabaseAndNeverModifiesIt() async throws {
        let (store, root) = try makeStore()
        let calibre = root.appendingPathComponent("Calibre Library")
        try FixtureFactory.calibreLibrary(at: calibre, books: 12)
        func snapshot() throws -> [String: Date] {
            var result: [String: Date] = [:]
            let e = FileManager.default.enumerator(at: calibre, includingPropertiesForKeys: [.contentModificationDateKey])!
            while let url = e.nextObject() as? URL {
                result[url.path] = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            return result
        }
        let before = try snapshot()
        let dbHash = try LibraryStore.sha256(fileAt: calibre.appendingPathComponent("metadata.db"))
        let library = try CalibreLibrary(folder: calibre)
        #expect(library.entries.count == 12)
        let result = await library.importAll(into: store, mode: .copy)
        #expect(result.added.count == 12)
        #expect(result.added.allSatisfy { $0.metadata.title.hasSuffix("(calibre edition)") })
        #expect(result.added.allSatisfy { $0.metadata.language == "en" })
        #expect(result.added.allSatisfy { $0.hasCover })
        #expect(result.added.contains { $0.metadata.rating == 4 })
        #expect(result.added.allSatisfy { $0.metadata.summary.hasPrefix("From calibre:") })
        #expect(try snapshot() == before)
        #expect(try LibraryStore.sha256(fileAt: calibre.appendingPathComponent("metadata.db")) == dbHash)
        #expect(!FileManager.default.fileExists(atPath: calibre.appendingPathComponent("metadata.db-wal").path))
    }

    @Test func searchSyntax() {
        var a = BookMetadata(title: "Pride and Prejudice", authors: ["Jane Austen"], series: "", language: "en", tags: ["Romance", "Classics"], rating: 5)
        a.published = "1813"
        let book = Book(id: 1, uuid: "a", metadata: a, files: [BookFile(id: 1, format: .epub, path: "x", isManaged: true, size: 1, hash: "h", addedAt: Date())],
                        hasCover: true, addedAt: Date(), modifiedAt: Date())
        let e = SearchIndex.Entry(book)
        #expect(SearchQuery("pride").matches(e))
        #expect(SearchQuery("austen pride").matches(e))
        #expect(!SearchQuery("austen -pride").matches(e))
        #expect(SearchQuery("author:austen").matches(e))
        #expect(!SearchQuery("title:austen").matches(e))
        #expect(SearchQuery("tag:roman").matches(e))
        #expect(SearchQuery("year:<1900").matches(e))
        #expect(!SearchQuery("year:>1900").matches(e))
        #expect(SearchQuery("rating:5").matches(e))
        #expect(SearchQuery("format:epub").matches(e))
        #expect(SearchQuery("\"pride and\"").matches(e))
        #expect(SearchQuery("missing:description").matches(e))
        #expect(!SearchQuery("missing:cover").matches(e))
        #expect(SearchQuery("PRÍDE").matches(e))
    }

    @Test func searchSpeedAt10000Books() {
        let specs = FixtureFactory.specs(count: 10_000, seed: 11)
        let books = specs.enumerated().map { i, s in
            Book(id: BookID(i), uuid: "\(i)", metadata: BookMetadata(title: s.title, authors: [s.author], series: s.series, publisher: s.publisher,
                                                                       published: String(s.year), language: s.language, summary: s.summary, tags: s.tags),
                 files: [], hasCover: true, addedAt: Date(), modifiedAt: Date())
        }
        let index = SearchIndex(books)
        for query in ["lantern", "author:vance", "tag:mystery year:>1900", "-fiction harbour"] {
            let start = Date()
            _ = index.search(SearchQuery(query))
            #expect(Date().timeIntervalSince(start) < 0.1, "\(query)")
        }
    }
}

@Suite("Conversion and devices", .serialized)
struct ConversionTests {
    @Test func epubToMOBIRoundTrip() throws {
        let book = try EPUBBook(url: Fixture.url("alice.epub"))
        let start = Date()
        let mobi = try MOBIWriter.mobi(from: book)
        #expect(Date().timeIntervalSince(start) < 5)
        let file = try MOBIFile(data: mobi)
        #expect(file.mobi6 != nil)
        #expect(file.metadata.title == book.metadata.title)
        #expect(file.metadata.authors == book.metadata.authors)
        #expect(file.coverData() != nil)
        let text = String(decoding: try file.text(file.mobi6!), as: UTF8.self)
        #expect(text.contains("White Rabbit"))
        #expect(text.contains("<guide>"))
        #expect(!text.contains("filepos=SW"))
        // And back to EPUB: contents survive.
        let epub = try EPUBBook(archive: ZipArchive(data: MOBIConverter.epub(from: file)))
        #expect(epub.readingOrder.count > 5)
        #expect(!epub.toc.isEmpty)
    }

    @Test(arguments: ["alice.azw3", "yellow-wallpaper.mobi", "modest-proposal.azw3"])
    func conversionsAreFast(_ name: String) throws {
        let url = Fixture.url(name)
        let start = Date()
        let format = BookFormat(url: url)!
        let data = try Converter.convert(url, from: format, to: .epub, metadata: MOBIFile(url: url).metadata, cover: nil)
        #expect(Date().timeIntervalSince(start) < 5)
        let book = try EPUBBook(archive: ZipArchive(data: data))
        #expect(book.coverData() != nil)
        #expect(!book.toc.isEmpty)
    }

    @MainActor @Test func epubToPDF() async throws {
        let url = Fixture.url("yellow-wallpaper.epub")
        let book = try EPUBBook(url: url)
        let start = Date()
        let data = try await EPUBToPDF.pdf(from: url, metadata: book.metadata, cover: book.coverData())
        let seconds = Date().timeIntervalSince(start)
        print("EPUB to PDF took \(String(format: "%.2f", seconds)) s")
        #expect(seconds < 5)
        let out = Fixture.temporaryDirectory().appendingPathComponent("out.pdf")
        try data.write(to: out)
        let info = try PDFInfo(url: out)
        #expect(info.pageCount > 10)
        #expect(info.metadata.title == book.metadata.title)
        #expect(PDFInfo.cover(url: out) != nil)
        let doc = PDFDocument(url: out)
        #expect((doc?.outlineRoot?.numberOfChildren ?? 0) > 0)
    }

    @Test func tidyFixesCommonFaults() throws {
        // A broken EPUB: compressed mimetype not first, missing language, an unlisted image,
        // a listed file that doesn't exist, malformed XHTML, no nav.
        var writer = ZipWriter()
        try writer.add("META-INF/container.xml", string: "<?xml version=\"1.0\"?><container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>")
        try writer.add("mimetype", data: Data("application/epub+zip".utf8), compress: true)
        try writer.add("OEBPS/content.opf", string: """
        <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Broken</dc:title><dc:identifier id="id">urn:uuid:1</dc:identifier></metadata>
        <manifest><item id="c1" href="one.xhtml" media-type="text/html"/><item id="gone" href="missing.xhtml" media-type="application/xhtml+xml"/></manifest>
        <spine><itemref idref="c1"/><itemref idref="gone"/></spine></package>
        """)
        try writer.add("OEBPS/one.xhtml", string: "<html><body><p>Unclosed paragraph<br><p>Another &nbsp; one</body></html>")
        try writer.add("OEBPS/picture.png", data: TestImages.png(width: 10, height: 10))
        let (data, report) = try EPUBTidy.tidy(writer.finish())
        #expect(report.fixes.count >= 5)
        let book = try EPUBBook(archive: ZipArchive(data: data))
        #expect(book.archive.entries.first?.path == "mimetype")
        #expect(book.archive.entries.first?.method == 0)
        #expect(!book.metadata.language.isEmpty)
        #expect(book.manifest.contains { $0.path == "OEBPS/picture.png" })
        #expect(!book.manifest.contains { $0.path == "OEBPS/missing.xhtml" })
        #expect(book.manifest.contains { $0.properties.contains("nav") })
        #expect(book.item(path: "OEBPS/one.xhtml")?.mediaType == "application/xhtml+xml")
        _ = try XMLDocument(data: book.archive.read("OEBPS/one.xhtml"), options: [])
        // A clean book gets few or no changes and stays readable.
        let (clean, _) = try EPUBTidy.tidy(Data(contentsOf: Fixture.url("alice.epub")))
        #expect(try EPUBBook(archive: ZipArchive(data: clean)).readingOrder.count == EPUBBook(url: Fixture.url("alice.epub")).readingOrder.count)
    }

    @Test func comics() throws {
        var spec = FixtureFactory.Spec(title: "Harbour Lights", author: "Felix Arden")
        spec.series = "Harbour"
        spec.seriesIndex = 2
        let comic = try ComicArchive(archive: ZipArchive(data: FixtureFactory.cbz(spec, pages: 5)))
        #expect(comic.pages.count == 5)
        #expect(comic.metadata.series == "Harbour")
        #expect(comic.metadata.seriesIndex == 2)
        #expect(comic.metadata.authors == ["Felix Arden"])
        let pdf = try ComicToPDF.pdf(from: comic, title: "Harbour Lights")
        let out = Fixture.temporaryDirectory().appendingPathComponent("comic.pdf")
        try pdf.write(to: out)
        #expect(try PDFInfo(url: out).pageCount == 5)
    }

    @Test func pdfDetails() throws {
        var spec = FixtureFactory.Spec(title: "Notes on the Tide Clock", author: "Ottilie Marsh")
        spec.tags = ["Essays"]
        let url = Fixture.temporaryDirectory().appendingPathComponent("tide.pdf")
        try FixtureFactory.pdf(spec).write(to: url)
        let inspected = try BookInspector.inspect(url)
        #expect(inspected.format == .pdf)
        #expect(inspected.metadata.title == "Notes on the Tide Clock")
        #expect(inspected.metadata.authors == ["Ottilie Marsh"])
        #expect(inspected.metadata.tags == ["Essays"])
        #expect(inspected.cover != nil)
    }

    @Test func sendToKoboAndKindle() throws {
        let root = Fixture.temporaryDirectory()
        let kobo = root.appendingPathComponent("KOBOeReader")
        let kindle = root.appendingPathComponent("Kindle")
        try FixtureFactory.readerLayout(.kobo, at: kobo)
        try FixtureFactory.readerLayout(.kindle, at: kindle)
        let koboDevice = try #require(DeviceDetector.identify(root: kobo))
        let kindleDevice = try #require(DeviceDetector.identify(root: kindle))
        #expect(koboDevice.kind == .kobo)
        #expect(kindleDevice.kind == .kindle)
        #expect(kindleDevice.booksFolder.lastPathComponent == "documents")
        #expect(DeviceDetector.identify(root: root) == nil)

        let epub = Fixture.url("modest-proposal.epub")
        let metadata = try EPUBBook(url: epub).metadata
        let book = Book(id: 1, uuid: "u", metadata: metadata, files: [BookFile(id: 1, format: .epub, path: epub.path, isManaged: false, size: 1, hash: "h", addedAt: Date())],
                        hasCover: false, addedAt: Date(), modifiedAt: Date())
        let koboPlan = SendPlan.make(for: book, device: koboDevice)
        #expect(koboPlan.step == .copy(.epub))
        let kindlePlan = SendPlan.make(for: book, device: kindleDevice)
        #expect(kindlePlan.step == .convert(from: .epub, to: .mobi))

        let onKobo = try DeviceSender.copy(epub, named: koboPlan.fileName, to: koboDevice)
        #expect(onKobo.deletingLastPathComponent().standardizedFileURL == kobo.standardizedFileURL)
        let mobi = try Converter.convert(epub, from: .epub, to: .mobi, metadata: metadata, cover: nil)
        let onKindle = try DeviceSender.write(mobi, named: kindlePlan.fileName, to: kindleDevice)
        #expect(onKindle.path.contains("/documents/"))
        #expect(try MOBIFile(url: onKindle).metadata.title == metadata.title)
        #expect(DeviceSender.booksOnDevice(kindleDevice).count == 1)
        // No temporary files left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: kindleDevice.booksFolder.path).allSatisfy { !$0.hasSuffix(".part") })

        // DRM books are never converted for a device.
        var locked = book
        locked.protection = .adobeAdept
        if case .unsupported = SendPlan.make(for: locked, device: kindleDevice).step {} else { Issue.record("protected book was planned") }
    }

    @Test func openLibraryRequestsSendOnlyISBNOrTitleAndAuthor() {
        let ol = OpenLibrary()
        let byISBN = ol.requests(isbn: "978-0-14-044934-1", title: "Ignored", author: "Ignored")
        #expect(byISBN.map(\.absoluteString) == ["https://openlibrary.org/isbn/9780140449341.json"])
        let byTitle = ol.requests(isbn: nil, title: "Pride and Prejudice", author: "Jane Austen")[0]
        let items = URLComponents(url: byTitle, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(Set(items.map(\.name)) == ["title", "author", "limit", "fields"])
        #expect(items.first { $0.name == "title" }?.value == "Pride and Prejudice")
    }

    @Test func lookupComparison() {
        let current = BookMetadata(title: "Pride & Prejudice", authors: ["Jane Austen"], language: "en")
        var found = BookMetadata(title: "Pride and Prejudice", authors: ["Jane Austen"], publisher: "T. Egerton", published: "1813", language: "en")
        found.identifiers["isbn"] = "9780140449341"
        let diff = MetadataField.differences(current: current, candidate: found)
        #expect(diff == [.title, .publisher, .published, .isbn])
        var merged = current
        for f in [MetadataField.publisher, .isbn] { f.apply(from: found, to: &merged) }
        #expect(merged.publisher == "T. Egerton")
        #expect(merged.title == "Pride & Prejudice")
        #expect(merged.isbn == "9780140449341")
    }
}
