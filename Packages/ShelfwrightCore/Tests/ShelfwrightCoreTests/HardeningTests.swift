import Foundation
import Testing
@testable import ShelfwrightCore

/// Collects what would have gone to the Trash.
private final class TestTrash: @unchecked Sendable {
    let folder = Fixture.temporaryDirectory()
    private let lock = NSLock()
    private var names: [String] = []
    var contents: [String] { lock.withLock { names } }
    func add(_ url: URL) throws {
        try lock.withLock {
            try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("\(names.count)-\(url.lastPathComponent)"))
            names.append(url.lastPathComponent)
        }
    }
    func data(_ i: Int) throws -> Data { try Data(contentsOf: folder.appendingPathComponent("\(i)-\(contents[i])")) }
}

private func makeStore(_ trash: TestTrash) throws -> (LibraryStore, URL) {
    let root = Fixture.temporaryDirectory()
    let locations = LibraryLocations(libraryFolder: root.appendingPathComponent("Library"), supportFolder: root.appendingPathComponent("Support"),
                                     cacheFolder: root.appendingPathComponent("Cache"))
    return (try LibraryStore(locations: locations, trash: { try trash.add($0) }), root)
}

private func epub(_ files: [String: String], package: String) throws -> Data {
    var writer = ZipWriter()
    try writer.add("mimetype", string: "application/epub+zip", compress: false)
    try writer.add("META-INF/container.xml", string: "<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"p.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>")
    try writer.add("p.opf", string: package)
    for (path, text) in files { try writer.add(path, string: text) }
    return writer.finish()
}

private func package(_ metadata: String, doctype: String = "") -> String {
    "<?xml version=\"1.0\"?>\(doctype)<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\(metadata)</metadata><manifest/><spine/></package>"
}

@Suite("Hostile books")
struct HostileBookTests {
    @Test func aBookCannotReadOtherFiles() throws {
        let secret = Fixture.temporaryDirectory().appendingPathComponent("secret.txt")
        try Data("TOPSECRET".utf8).write(to: secret)
        let doctype = "<!DOCTYPE package [<!ENTITY x SYSTEM \"\(secret.absoluteString)\">]>"
        let data = try epub([:], package: package("<dc:title>A&x;B</dc:title>", doctype: doctype))
        let title = (try? EPUBBook(archive: ZipArchive(data: data)))?.metadata.title ?? ""
        #expect(!title.contains("TOPSECRET"))
        let html = "<?xml version=\"1.0\"?><!DOCTYPE html [<!ENTITY x SYSTEM \"\(secret.absoluteString)\">]><html><head/><body><p>&x;</p></body></html>"
        #expect(!MOBIConverter.normalizeXHTML(html, title: "", language: "").contains("TOPSECRET"))
    }

    @Test(arguments: ["inf", "nan", "1e300", "-1e300", "4"]) func absurdNumbers(value: String) async throws {
        let data = try epub([:], package: package("<dc:title>T</dc:title><dc:creator>A</dc:creator><meta name=\"calibre:series\" content=\"S\"/><meta name=\"calibre:series_index\" content=\"\(value)\"/><meta name=\"calibre:rating\" content=\"\(value)\"/>"))
        let (store, root) = try makeStore(TestTrash())
        let url = root.appendingPathComponent("b.epub")
        try data.write(to: url)
        let result = await Importer(store: store, mode: .copy).run([url])
        let book = try #require(result.added.first)
        _ = MetadataField.series.value(book.metadata)
        // The details are still there after the library is opened again.
        let again = try LibraryStore(locations: store.locations)
        #expect(await again.book(book.id)?.metadata.title == "T")
        #expect(await again.book(book.id)?.metadata.series == "S")
    }

    @Test func seriesNumbersOfAnySize() {
        #expect(EPUBWriter.formatIndex(3) == "3")
        #expect(EPUBWriter.formatIndex(2.5) == "2.5")
        for value in [Double.infinity, -.infinity, .nan, 1e300] { _ = EPUBWriter.formatIndex(value) }
    }

    @Test(.timeLimit(.minutes(1))) func aDescriptionMadeToBeSlowIsQuick() {
        #expect(HTMLText.plain("<p>One <b>two</b></p><p>3 &lt; 4</p>") == "One two\n\n3 < 4")
        _ = HTMLText.plain(String(repeating: "<", count: 1_000_000))
        _ = HTMLText.plain(String(repeating: "<a ", count: 300_000))
    }

    @Test func aSmallFileCannotUnpackWithoutEnd() throws {
        // Zeros, packed about 1,000 to 1, claiming to be small.
        let packed = try Deflate.deflate(Data(count: ZipArchive.maxEntrySize + (1 << 20)))
        #expect(packed.count < 4 << 20)
        #expect(throws: ZipError.self) { try Deflate.inflate(packed, expectedSize: 10) }
    }

    /// Flips bytes in real books. Whatever comes out, reading and converting them must return or throw, not crash.
    @Test(arguments: ["alice.azw3", "alice.mobi", "yellow-wallpaper.mobi", "modest-proposal.azw3", "modest-proposal.epub"])
    func damagedBooksNeverCrash(name: String) throws {
        let original = [UInt8](try Data(contentsOf: Fixture.url(name)))
        var random = SeededRandom(seed: UInt64(truncatingIfNeeded: name.utf8.reduce(7) { $0 &* 31 &+ Int($1) }))
        let deadline = Date().addingTimeInterval(Double(ProcessInfo.processInfo.environment["SW_FUZZ_SECONDS"] ?? "") ?? 4)
        var rounds = 0
        while Date() < deadline {
            rounds += 1
            var bytes = original
            // Mostly the headers, where counts and offsets are.
            for _ in 0..<Int.random(in: 1...12, using: &random) {
                let limit = Bool.random(using: &random) ? min(bytes.count, 12_000) : bytes.count
                bytes[Int.random(in: 0..<limit, using: &random)] = [0, 0xFF, 0x7F, 0x80, UInt8.random(in: 0...255, using: &random)].randomElement(using: &random)!
            }
            if rounds % 7 == 0 { bytes.removeLast(Int.random(in: 1..<bytes.count, using: &random)) }
            let data = Data(bytes)
            if name.hasSuffix("epub") {
                if let book = try? EPUBBook(archive: ZipArchive(data: data)) {
                    _ = book.coverData()
                    _ = try? EPUBWriter.rewrite(book, metadata: book.metadata)
                }
                _ = try? EPUBTidy.tidy(data)
            } else if let file = try? MOBIFile(data: data) {
                _ = file.metadata
                _ = file.coverData()
                // Converting takes longer; indexes and text are where the counts are.
                for h in [file.mobi6, file.kf8].compactMap({ $0 }) {
                    _ = try? file.text(h)
                    for index in [h.ncxIndex, h.skeletonIndex, h.fragmentIndex] where index != 0xFFFF_FFFF { _ = try? MOBIIndex(db: file.db, start: index + h.recordStart) }
                }
                if rounds % 5 == 0 { _ = try? MOBIConverter.epub(from: file) }
            }
        }
        print("\(name): \(rounds) damaged copies")
    }

    @Test func damagedHuffmanTables() throws {
        var random = SeededRandom(seed: 11)
        for _ in 0..<3_000 {
            var huff = Data("HUFF".utf8), cdic = Data("CDIC".utf8)
            huff.appendBE(UInt32(24)); huff.appendBE(UInt32(24)); huff.appendBE(UInt32(24 + 1024)); huff.appendBE(UInt32(0)); huff.appendBE(UInt32(0))
            for _ in 0..<(256 + 64) { huff.appendBE(UInt32.random(in: 0...UInt32.max, using: &random)) }
            cdic.appendBE(UInt32(16)); cdic.appendBE(UInt32.random(in: 0...UInt32.max, using: &random)); cdic.appendBE(UInt32.random(in: 0...40, using: &random))
            for _ in 0..<64 { cdic.appendBE(UInt16.random(in: 0...200, using: &random)) }
            guard var reader = try? HuffCDIC(huff: huff, cdics: [cdic]) else { continue }
            _ = try? reader.decompress(Data((0..<40).map { _ in UInt8.random(in: 0...255, using: &random) }))
        }
    }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("No book is lost")
struct KeepBooksTests {
    @Test func theOriginalGoesToTheTrashWithItsBook() async throws {
        let trash = TestTrash()
        let (store, _) = try makeStore(trash)
        let source = Fixture.url("alice.epub")
        let book = try #require(await Importer(store: store, mode: .copy).run([source]).added.first)
        _ = try await store.writeDetailsToEPUB(book.id)
        try await store.remove([book.id])
        #expect(trash.contents.count == 2)
        let i = try #require(trash.contents.firstIndex { $0.contains("(original)") })
        #expect(try trash.data(i) == Data(contentsOf: source))
    }

    @Test func aConversionDoesNotReplaceABookForGood() async throws {
        let trash = TestTrash()
        let (store, root) = try makeStore(trash)
        let source = Fixture.url("alice.epub")
        let book = try #require(await Importer(store: store, mode: .copy).run([source]).added.first)
        let updated = try await store.addFormat(.epub, data: Data("converted".utf8), to: book.id)
        #expect(try trash.data(0) == Data(contentsOf: source))
        #expect(try Data(contentsOf: store.url(for: updated.files[0])) == Data("converted".utf8))
        // A file left where it is stays untouched.
        let own = root.appendingPathComponent("own.epub")
        try FileManager.default.copyItem(at: Fixture.url("modest-proposal.epub"), to: own)
        let external = try #require(await Importer(store: store, mode: .inPlace).run([own]).added.first)
        await #expect(throws: LibraryError.hasOwnFile(.epub)) { try await store.addFormat(.epub, data: Data("x".utf8), to: external.id) }
        #expect(await store.book(external.id)?.files.first?.hash == external.files[0].hash)
    }

    @Test func identicalFilesAtTheSameMomentAreAddedOnce() async throws {
        let (store, root) = try makeStore(TestTrash())
        let folder = root.appendingPathComponent("in")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<16 { try FileManager.default.copyItem(at: Fixture.url("modest-proposal.epub"), to: folder.appendingPathComponent("\(i).epub")) }
        let result = await Importer(store: store, mode: .copy, concurrency: 16).run([folder])
        #expect(result.added.count == 1)
        #expect(result.duplicates.count == 15)
        #expect(await store.count == 1)
    }

    @Test func writingDetailsLeavesEveryOtherFileAsItWas() throws {
        let archive = try ZipArchive(url: Fixture.url("alice.epub"))
        let book = try EPUBBook(archive: archive)
        var metadata = book.metadata
        metadata.title = "Changed"
        let written = try ZipArchive(data: EPUBWriter.rewrite(book, metadata: metadata))
        #expect(written.entries.first?.path == "mimetype")
        for entry in archive.entries where !entry.isDirectory && entry.path != book.packagePath && entry.path != "mimetype" {
            let copy = try #require(written.entry(entry.path))
            #expect(copy.crc32 == entry.crc32)
            #expect(try written.read(copy) == archive.read(entry))
        }
        #expect(try EPUBBook(archive: written).metadata.title == "Changed")
    }

    @Test func movingTheLibrary() throws {
        let fm = FileManager.default
        let old = Fixture.temporaryDirectory(), new = Fixture.temporaryDirectory()
        try fm.createDirectory(at: old.appendingPathComponent("A/B"), withIntermediateDirectories: true)
        try Data("book".utf8).write(to: old.appendingPathComponent("A/B/b.epub"))
        try Data("two".utf8).write(to: old.appendingPathComponent("A/c.epub"))
        // Into a folder inside the library: no endless copy.
        let inside = old.appendingPathComponent("New")
        try fm.createDirectory(at: inside, withIntermediateDirectories: true)
        try LibraryMover.copyBooks(from: old, to: inside)
        #expect(try Data(contentsOf: inside.appendingPathComponent("A/B/b.epub")) == Data("book".utf8))
        #expect(!fm.fileExists(atPath: inside.appendingPathComponent("New").path))
        try fm.removeItem(at: inside)
        // A half-copied or different file is never taken for the book.
        try fm.createDirectory(at: new.appendingPathComponent("A/B"), withIntermediateDirectories: true)
        try Data("bo".utf8).write(to: new.appendingPathComponent("A/B/b.epub"))
        #expect(throws: LibraryError.self) { try LibraryMover.copyBooks(from: old, to: new) }
        try fm.removeItem(at: new.appendingPathComponent("A/B/b.epub"))
        try LibraryMover.copyBooks(from: old, to: new)
        try LibraryMover.copyBooks(from: old, to: new)
        #expect(try Data(contentsOf: new.appendingPathComponent("A/B/b.epub")) == Data("book".utf8))
    }

    @Test func sendingAgainReplacesTheCopyOnTheReader() throws {
        let root = Fixture.temporaryDirectory()
        let device = ReaderDevice(id: "1", name: "K", root: root, kind: .kobo, booksFolderName: "")
        let first = try DeviceSender.write(Data("one".utf8), named: "b.epub", to: device)
        _ = try DeviceSender.write(Data("two".utf8), named: "b.epub", to: device)
        #expect(try Data(contentsOf: first) == Data("two".utf8))
        #expect(throws: (any Error).self) { try DeviceSender.copy(root.appendingPathComponent("missing"), named: "c.epub", to: device) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["b.epub"])
    }
}
