#if DEBUG
import AppKit
import PDFKit
import ShelfwrightCore
import SwiftUI

/// The brief's acceptance journeys, run inside the real app (Debug builds only, launched with
/// -ShelfwrightJourneys <name>). They use their own library ("Shelfwright Journeys"), drive the
/// app's model, reader and windows directly, and never post mouse or keyboard events. The report
/// goes to the container's tmp/<name>/report.md. Real fixture books are read from tmp/journey-input.
@MainActor
enum Journeys {
    struct Check {
        let journey: String
        let name: String
        let passed: Bool
        let detail: String
    }

    static var checks: [Check] = []

    static func check(_ journey: String, _ name: String, _ condition: Bool, _ detail: String = "") {
        checks.append(Check(journey: journey, name: name, passed: condition, detail: detail))
        log.info("Journey \(journey, privacy: .public) – \(name, privacy: .public): \(condition ? "PASS" : "FAIL", privacy: .public) \(detail, privacy: .public)")
    }

    static func wait(_ seconds: Double = 60, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    static func idle(_ model: AppModel) async {
        await model.importTask?.value
        _ = await wait(120) { model.jobs.isEmpty }
        try? await Task.sleep(for: .milliseconds(400))
    }

    static func run(model: AppModel, output: URL) async {
        checks = []
        let fm = FileManager.default
        try? fm.removeItem(at: output)
        try? fm.createDirectory(at: output, withIntermediateDirectories: true)
        let tmp = fm.temporaryDirectory
        let input = tmp.appendingPathComponent("journey-input")
        let real = ((try? fm.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)) ?? []).filter { BookFormat(url: $0) != nil }
        var timings: [String] = []

        // Start from an empty journey library with no reader windows left over.
        for window in NSApp.windows where window.title != "Shelfwright" && window.isVisible && window.identifier?.rawValue.hasPrefix("reader") == true { window.close() }
        if !model.books.isEmpty { model.removeBooks(Array(model.books.keys)); _ = await wait(30) { model.books.isEmpty } }

        // 1. A mixed folder of 500 books: details and covers right, duplicates found.
        let folder = tmp.appendingPathComponent("journey-500")
        try? fm.removeItem(at: folder)
        let summary = try? await Task.detached { try FixtureFactory.mixedFolder(at: folder, count: 500, realBooks: real) }.value
        check("1 Import", "Fixture folder has 500 books", summary?.total == 500, "real fixtures: \(real.count)")
        let start = Date()
        model.addBooks([folder], mode: .copy)
        await idle(model)
        let seconds = Date().timeIntervalSince(start)
        timings.append("Import of 500 books: \(String(format: "%.1f", seconds)) s (target: 1,000 in under 60 s)")
        let expected = 500 - (summary?.exactCopies ?? 0)
        check("1 Import", "Every distinct book added", model.books.count == expected, "\(model.books.count) of \(expected)")
        check("1 Import", "Identical copies reported, not added", model.banner?.text.contains("\(summary?.exactCopies ?? -1) were already") == true, model.banner?.text ?? "")
        check("1 Import", "Every book has a cover", model.books.values.allSatisfy(\.hasCover))
        check("1 Import", "Import rate meets target", seconds < 30, String(format: "%.1f s", seconds))
        let alice = model.books.values.first { $0.metadata.title.contains("Alice") && $0.formats == [.epub] }
        check("1 Import", "Real EPUB details read", alice?.metadata.authors.first?.contains("Carroll") == true, alice?.authorLine ?? "missing")
        let azw3 = model.books.values.first { $0.formats == [.azw3] && $0.metadata.title.contains("Modest Proposal") }
        check("1 Import", "AZW3 details and cover read", azw3?.hasCover == true && azw3?.metadata.authors.isEmpty == false, azw3?.authorLine ?? "missing")
        model.place = .duplicates
        check("1 Import", "Duplicates found", model.duplicateGroups.count >= (summary?.sameWorkVariants ?? 1), "\(model.duplicateGroups.count) groups")
        model.place = .all
        let searchStart = Date()
        model.searchText = "author:carroll"
        model.refresh()
        let searchTime = Date().timeIntervalSince(searchStart)
        timings.append("Search over \(model.books.count) books: \(String(format: "%.1f", searchTime * 1000)) ms (target: under 100 ms)")
        check("1 Import", "Search answers under 100 ms", searchTime < 0.1 && !model.visible.isEmpty, "\(model.visible.count) hits")
        model.searchText = ""
        model.refresh()
        Snapshots.render(Snapshots.libraryWindow ?? NSWindow(), to: output.appendingPathComponent("journey1-library.png"))

        // 2. Edit one book and fifty at once; write into the EPUBs; reopen and confirm.
        let epubs = model.visible.filter { $0.formats == [.epub] && !$0.isProtected }
        if let one = epubs.first {
            var m = one.metadata
            m.title = "Journey Edited Title"
            m.subtitle = "A Shelfwright Check"
            model.updateMetadata([one.id: m], undoManager: nil)
            _ = await wait(10) { model.books[one.id]?.metadata.title == "Journey Edited Title" }
            check("2 Edit", "One book edited", model.books[one.id]?.metadata.title == "Journey Edited Title")
        }
        let fifty = Array(epubs.prefix(50))
        var changes: [BookID: BookMetadata] = [:]
        for b in fifty {
            var m = model.books[b.id]!.metadata
            m.tags.append("Journey batch")
            m.series = "Journey Series"
            changes[b.id] = m
        }
        model.updateMetadata(changes, undoManager: nil)
        _ = await wait(20) { fifty.allSatisfy { model.books[$0.id]?.metadata.series == "Journey Series" } }
        check("2 Edit", "Fifty books edited at once", fifty.allSatisfy { model.books[$0.id]?.metadata.tags.contains("Journey batch") == true }, "\(fifty.count) books")
        model.writeDetails(fifty.map(\.id))
        await idle(model)
        check("2 Edit", "Originals kept until confirmed", fifty.allSatisfy { model.books[$0.id]?.hasPendingOriginal == true })
        var confirmed = 0
        for b in fifty {
            guard let book = model.books[b.id], let url = model.fileURL(book, format: .epub), let epub = try? EPUBBook(url: url) else { continue }
            if epub.metadata.series == "Journey Series" && epub.metadata.tags.contains("Journey batch") { confirmed += 1 }
        }
        check("2 Edit", "Reopened EPUBs carry the new details", confirmed == fifty.count, "\(confirmed) of \(fifty.count)")
        if let one = epubs.first, let book = model.books[one.id], let url = model.fileURL(book, format: .epub), let epub = try? EPUBBook(url: url) {
            check("2 Edit", "Edited title and subtitle are in the file", epub.metadata.title == "Journey Edited Title" && epub.metadata.subtitle == "A Shelfwright Check", epub.metadata.title)
        }
        model.keepWrittenChanges(fifty.map(\.id))
        _ = await wait(20) { fifty.allSatisfy { model.books[$0.id]?.hasPendingOriginal == false } }
        check("2 Edit", "Keep Changes deletes the kept originals", fifty.allSatisfy { model.books[$0.id]?.hasPendingOriginal == false })

        // 3. Convert MOBI and AZW3 to EPUB, and an EPUB to PDF.
        let converted = output.appendingPathComponent("converted")
        try? fm.createDirectory(at: converted, withIntermediateDirectories: true)
        for (label, format) in [("MOBI", BookFormat.mobi), ("AZW3", .azw3)] {
            guard let book = model.books.values.first(where: { $0.formats == [format] && !$0.isProtected }) else {
                check("3 Convert", "\(label) fixture present", false)
                continue
            }
            let t0 = Date()
            model.convert(book.id, to: .epub)
            await idle(model)
            let took = Date().timeIntervalSince(t0)
            timings.append("\(label) to EPUB (\(book.title.prefix(30))): \(String(format: "%.2f", took)) s (target: under 5 s)")
            let updated = model.books[book.id]
            let url = updated.flatMap { model.fileURL($0, format: .epub) }
            let epub = url.flatMap { try? EPUBBook(url: $0) }
            check("3 Convert", "\(label) to EPUB keeps cover, contents and details",
                  epub?.coverData() != nil && (epub?.toc.isEmpty == false) && epub?.metadata.title == book.metadata.title,
                  "\(epub?.readingOrder.count ?? 0) documents, \(epub?.toc.count ?? 0) contents entries")
            check("3 Convert", "\(label) to EPUB under 5 s", took < 5, String(format: "%.2f s", took))
            if let url { try? fm.copyItem(at: url, to: converted.appendingPathComponent("\(label)-\(url.lastPathComponent)")) }
        }
        if let book = model.books.values.first(where: { $0.formats == [.epub] && $0.metadata.title.contains("Yellow") }) ?? epubs.dropFirst(60).first {
            let t0 = Date()
            model.convert(book.id, to: .pdf)
            await idle(model)
            let took = Date().timeIntervalSince(t0)
            timings.append("EPUB to PDF (\(book.title.prefix(30))): \(String(format: "%.2f", took)) s (target: under 5 s)")
            let url = model.books[book.id].flatMap { model.fileURL($0, format: .pdf) }
            let pdf = url.flatMap { PDFDocument(url: $0) }
            check("3 Convert", "EPUB to PDF has pages, outline and details", (pdf?.pageCount ?? 0) > 3 && pdf?.outlineRoot != nil,
                  "\(pdf?.pageCount ?? 0) pages")
            check("3 Convert", "EPUB to PDF under 5 s", took < 5, String(format: "%.2f s", took))
            if let url { try? fm.copyItem(at: url, to: converted.appendingPathComponent(url.lastPathComponent)) }
        }
        if let book = epubs.dropFirst(70).first {
            model.tidy(book.id)
            await idle(model)
            check("3 Convert", "Tidy runs and reports", model.tidyReport != nil, "\(model.tidyReport?.fixes.count ?? -1) fixes")
            model.tidyReport = nil
        }

        // 4. Read an EPUB: change settings, highlight, search, close, return to the same place.
        if let book = model.books.values.first(where: { $0.metadata.title.contains("Alice") && $0.formats.contains(.epub) }) {
            EPUBReaderModel.current = nil
            ReaderOpener.open(book.id, model: model)
            let opened = await wait(30) { EPUBReaderModel.current?.isReady == true }
            check("4 Read", "Reader opens the book", opened, "windows: " + NSApp.windows.map { "\($0.title) visible \($0.isVisible)" }.joined(separator: ", ")
                  + "; model \(EPUBReaderModel.current == nil ? "none" : "yes"), web view \(EPUBReaderModel.current?.webView == nil ? "none" : "yes"), log: \(EPUBReaderModel.current?.navigationLog.joined(separator: "; ") ?? "")")
            if let web = EPUBReaderModel.current?.webView {
                let url = web.url?.absoluteString ?? "none"
                let pageText = (try? await web.evaluateJavaScript("document.body ? document.body.innerText.length : -1")) as? Int ?? -2
                let script = (try? await web.callAsyncJavaScript("return typeof window.sw", arguments: [:], contentWorld: .defaultClient)) as? String ?? "error"
                check("4 Read", "Diagnostics", true, "url \(url), body text \(pageText), sw \(script), loading \(web.isLoading), log: \(EPUBReaderModel.current?.navigationLog.joined(separator: "; ") ?? "")")
                if let image = try? await web.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: output.appendingPathComponent("journey4-page.png"))
                }
            }
            if let reader = EPUBReaderModel.current {
                var settings = reader.settings
                settings.fontSize = 120
                settings.theme = .sepia
                settings.followsAppearance = false
                settings.font = .garamond
                reader.settings = settings
                try? await Task.sleep(for: .milliseconds(600))
                reader.nextChapter()
                _ = await wait(10) { reader.current >= 1 }
                try? await Task.sleep(for: .milliseconds(1200))
                for _ in 0..<2 { reader.next(); try? await Task.sleep(for: .milliseconds(500)) }
                _ = await reader.callResult("""
                const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n;
                while ((n = w.nextNode()) && n.nodeValue.trim().length < 60) {}
                if (!n) { return false; }
                const r = document.createRange(); r.setStart(n, 5); r.setEnd(n, 45);
                const s = getSelection(); s.removeAllRanges(); s.addRange(r); return true;
                """, [:])
                // A window in the background gets no selection-change events, so read the selection directly.
                if let sel = await reader.callResult("return sw.selection()", [:]) as? [String: Any],
                   let start = sel["start"] as? Int, let end = sel["end"] as? Int, let text = sel["text"] as? String {
                    reader.selection = (start, end, text)
                }
                check("4 Read", "Text selection maps to book offsets", reader.selection != nil, reader.selection?.text ?? "")
                reader.highlightSelection(note: "Journey note")
                _ = await wait(5) { reader.annotations.contains { $0.kind == .highlight } }
                check("4 Read", "Highlight with a note saved", reader.annotations.contains { $0.kind == .highlight && $0.note == "Journey note" })
                reader.toggleBookmark()
                _ = await wait(5) { reader.annotations.contains { $0.kind == .bookmark } }
                check("4 Read", "Bookmark saved", reader.annotations.contains { $0.kind == .bookmark })
                reader.searchQuery = "Rabbit"
                reader.search()
                _ = await wait(10) { !reader.searchHits.isEmpty }
                check("4 Read", "Search in book finds matches", !reader.searchHits.isEmpty, "\(reader.searchHits.count) matches")
                // Jump deep into a chapter so the position test means something.
                if let hit = reader.searchHits.max(by: { $0.offset < $1.offset }) {
                    reader.go(to: hit)
                    try? await Task.sleep(for: .milliseconds(2000))
                }
                let place = (reader.current, reader.offset)
                check("4 Read", "Search result opens mid-chapter", reader.offset > 500, "chapter \(reader.current), offset \(reader.offset), page \(reader.page + 1) of \(reader.pages)")
                await reader.saveNow()
                if let window = NSApp.windows.first(where: { $0.title == book.title }) {
                    Snapshots.render(window, to: output.appendingPathComponent("journey4-reader.png"))
                    window.close()
                }
                try? await Task.sleep(for: .milliseconds(800))
                EPUBReaderModel.current = nil
                ReaderOpener.open(book.id, model: model)
                let reopened = await wait(30) { EPUBReaderModel.current?.isReady == true }
                try? await Task.sleep(for: .milliseconds(1500))
                if reopened, let again = EPUBReaderModel.current {
                    check("4 Read", "Returns to the same chapter", again.current == place.0, "chapter \(again.current) vs \(place.0)")
                    check("4 Read", "Returns to the same place", abs(again.offset - place.1) < 600, "offset \(again.offset) vs \(place.1)")
                    check("4 Read", "Settings remembered", again.settings.fontSize == 120 && again.settings.theme == .sepia && again.settings.font == .garamond)
                    check("4 Read", "Highlights remembered", again.annotations.contains { $0.note == "Journey note" })
                    Snapshots.render(NSApp.windows.first(where: { $0.title == book.title }) ?? NSWindow(), to: output.appendingPathComponent("journey4-reader-reopened.png"))
                    NSApp.windows.first(where: { $0.title == book.title })?.close()
                } else {
                    check("4 Read", "Reader reopens", false)
                }
                var reset = ReaderSettings()
                reset.followsAppearance = true
                reset.save()
            }
        } else {
            check("4 Read", "Alice EPUB present", false)
        }

        // 5. Send to readers laid out like a Kobo and a Kindle; import calibre; a protected book.
        for kind in [ReaderKind.kobo, .kindle] {
            let root = tmp.appendingPathComponent("journey-\(kind.rawValue)")
            try? fm.removeItem(at: root)
            try? FixtureFactory.readerLayout(kind, at: root)
            guard let device = DeviceDetector.identify(root: root) else { check("5 Send", "\(kind.displayName) recognised", false); continue }
            check("5 Send", "\(kind.displayName) recognised", device.kind == kind)
            let ids = model.visible.filter { !$0.isProtected && ($0.formats.contains(.epub) || $0.formats.contains(.azw3)) }.prefix(5).map(\.id)
            model.send(Array(ids), to: device)
            await idle(model)
            let files = DeviceSender.booksOnDevice(device)
            let expectedExt = kind == .kindle ? ["mobi", "azw3"] : ["epub"]
            check("5 Send", "Books copied to the \(kind.displayName) in its format", files.count == ids.count && files.allSatisfy { expectedExt.contains(($0 as NSString).pathExtension) },
                  files.sorted().joined(separator: ", "))
            if kind == .kindle, let mobi = files.first(where: { $0.hasSuffix(".mobi") }) {
                let file = try? MOBIFile(url: device.booksFolder.appendingPathComponent(mobi))
                check("5 Send", "Converted Kindle book opens with details and cover", file?.metadata.title.isEmpty == false && file?.coverData() != nil, file?.metadata.title ?? "")
            }
        }
        let calibre = tmp.appendingPathComponent("journey-calibre")
        try? fm.removeItem(at: calibre)
        try? FixtureFactory.calibreLibrary(at: calibre, books: 12)
        let before = model.books.count
        let dbHash = try? LibraryStore.sha256(fileAt: calibre.appendingPathComponent("metadata.db"))
        model.importCalibre(calibre)
        await idle(model)
        check("5 Calibre", "calibre library imported", model.books.count == before + 12, "\(model.books.count - before) added")
        check("5 Calibre", "calibre's details win", model.books.values.filter { $0.metadata.title.hasSuffix("(calibre edition)") }.count == 12)
        check("5 Calibre", "calibre library untouched", (try? LibraryStore.sha256(fileAt: calibre.appendingPathComponent("metadata.db"))) == dbHash)
        let locked = tmp.appendingPathComponent("journey-locked")
        try? fm.removeItem(at: locked)
        try? FixtureFactory.protectedSamples(at: locked, mobiSource: real.first { $0.pathExtension == "mobi" })
        model.protectedNotice = []
        model.addBooks([locked])
        await idle(model)
        check("5 DRM", "Protected books get the kind message", model.protectedNotice.count == (real.contains { $0.pathExtension == "mobi" } ? 2 : 1),
              model.protectedNotice.map(\.title).joined(separator: ", "))
        if let lockedBook = model.protectedNotice.first {
            model.protectedNotice = []
            model.alert = nil
            ReaderOpener.open(lockedBook.id, model: model)
            check("5 DRM", "Opening a protected book explains instead", model.alert?.title.contains("protected") == true, model.alert?.message ?? "")
            model.alert = nil
            model.convert(lockedBook.id, to: .pdf)
            check("5 DRM", "Converting a protected book is refused", model.alert?.title.contains("protected") == true)
            model.alert = nil
        }
        model.protectedNotice = []

        // Report.
        let passed = checks.filter(\.passed).count
        var md = "# Shelfwright acceptance journeys\n\nRun inside the Debug app on \(Date().formatted()). \(passed) of \(checks.count) checks passed.\n\n"
        md += "## Measurements\n\n" + timings.map { "- \($0)" }.joined(separator: "\n") + "\n\n## Checks\n\n| Journey | Check | Result | Detail |\n|---|---|---|---|\n"
        for c in checks { md += "| \(c.journey) | \(c.name) | \(c.passed ? "pass" : "**FAIL**") | \(c.detail.replacingOccurrences(of: "|", with: "/")) |\n" }
        try? md.write(to: output.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
        try? Data().write(to: output.appendingPathComponent("done"))
    }
}
#endif
