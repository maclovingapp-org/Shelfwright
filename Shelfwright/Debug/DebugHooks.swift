#if DEBUG
import AppKit
import MaclovingOnboarding
import ShelfwrightCore
import SwiftUI

/// Debug-only automation: the generated sample library, offscreen window snapshots for design
/// review, and acceptance journeys run inside the real app. None of this exists in Release builds,
/// and the sample library lives in its own folder ("Shelfwright Fixtures"), never the real one.
@MainActor
enum DebugHooks {
    /// Seconds from process start to now (sysctl KERN_PROC_PID start time).
    static func secondsSinceLaunch() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return Date().timeIntervalSince1970 - started
    }

    static func run(_ options: LaunchOptions, model: AppModel) async {
        let launch = String(format: "%.2f", secondsSinceLaunch())
        try? "Library window loaded \(launch) s after the process started (\(model.books.count) books).\n"
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("launch.txt"), atomically: true, encoding: .utf8)
        if options.fixtures, model.books.isEmpty {
            await makeFixtureLibrary(model: model, count: options.fixtureCount)
        }
        if let folder = options.snapshots {
            await Snapshots.writeAll(to: folder, model: model)
        }
        if let folder = options.journeys {
            await Journeys.run(model: model, output: folder)
        }
    }

    static func makeFixtureLibrary(model: AppModel, count: Int) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shelfwright-fixtures-\(UUID().uuidString)")
        do {
            try await Task.detached { _ = try FixtureFactory.mixedFolder(at: folder, count: count) }.value
        } catch {
            log.error("Fixture generation failed")
            return
        }
        model.addBooks([folder], mode: .copy)
        while model.importTask != nil, !model.jobs.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        await model.importTask?.value
        // A few books in progress, a collection and a saved search, so every place has something.
        guard let store = model.store else { return }
        let books = model.visible
        for (i, book) in books.enumerated() where i % 9 == 2 {
            _ = try? await store.saveReadingLocation(ReadingLocation(spineIndex: 1, characterOffset: 0, progress: Double(i % 7 + 1) / 9), for: book.id)
        }
        _ = try? await store.createCollection("Winter reading", bookIDs: books.prefix(12).map(\.id))
        _ = try? await store.saveSearch(name: "Mysteries before 1900", query: "tag:mystery year:<1900")
        await model.reload()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Renders windows offscreen (no screen capture permission, no input) to PNG.
@MainActor
enum Snapshots {
    static func render(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Window render plus WebKit's snapshot of the page (offscreen rendering can't see WebKit's process).
    static func renderReader(_ window: NSWindow, reader: EPUBReaderModel, to url: URL) async {
        guard let frameView = window.contentView?.superview ?? window.contentView, let web = reader.webView else { return }
        frameView.layoutSubtreeIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        if let page = try? await web.takeSnapshot(configuration: nil) {
            let rect = web.convert(web.bounds, to: frameView)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            page.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func settle(_ seconds: Double = 1.2) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    static var libraryWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("library") == true || $0.title == "Shelfwright" }
    }

    static func writeAll(to folder: URL, model: AppModel) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let window = libraryWindow else { return }
        let sizes: [(String, CGSize)] = [("normal", CGSize(width: 1280, height: 820)), ("small", Metrics.minWindow)]
        let firstAuthorBook = model.visible.first { $0.metadata.authors.first != nil && $0.hasCover }
        let scenes: [(String, () -> Void)] = [
            ("shelf", {
                model.place = .all; model.viewMode = .shelf; model.shelfStyle = .spines
                if let b = firstAuthorBook { model.selection = [b.id]; model.focusedBook = b.id }
            }),
            ("list", { model.place = .all; model.viewMode = .list }),
            ("authors", { model.place = .authors }),
            ("covers", { model.place = .all; model.viewMode = .shelf; model.shelfStyle = .covers }),
            ("editor", {
                model.place = .all; model.viewMode = .shelf; model.shelfStyle = .spines
                if let b = firstAuthorBook { model.selection = [b.id]; model.isEditingCard = true }
            }),
            ("batch", {
                model.isEditingCard = false
                model.selection = Set(model.visible.prefix(6).map(\.id))
            }),
            ("duplicates", { model.selection = []; model.place = .duplicates }),
            ("search-empty", { model.place = .all; model.searchText = "zebra crossing" }),
        ]
        for (appearanceName, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for (sizeName, size) in sizes {
                window.setContentSize(size)
                for (name, setup) in scenes {
                    if sizeName == "small" && !["shelf", "list"].contains(name) { continue }
                    model.searchText = ""
                    setup()
                    await settle(name == "shelf" ? 2 : 1.2)
                    render(window, to: folder.appendingPathComponent("library-\(name)-\(sizeName)-\(appearanceName).png"))
                }
                model.searchText = ""
            }
            window.setContentSize(sizes[0].1)
        }
        // The reader, in both appearances, with the page drawn in by WebKit.
        if let book = model.visible.first(where: { $0.formats.contains(.epub) && !$0.isProtected }) {
            model.selection = []
            EPUBReaderModel.current = nil
            ReaderOpener.open(book.id, model: model)
            let deadline = Date().addingTimeInterval(20)
            while EPUBReaderModel.current?.isReady != true && Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
            if let reader = EPUBReaderModel.current, let window = NSApp.windows.first(where: { $0.title == book.title }) {
                window.setContentSize(CGSize(width: 980, height: 760))
                reader.nextChapter()
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    NSApp.appearance = NSAppearance(named: appearance)
                    window.appearance = NSAppearance(named: appearance)
                    reader.isDark = name == "dark"
                    reader.applySettings()
                    await settle(2)
                    await renderReader(window, reader: reader, to: folder.appendingPathComponent("reader-\(name).png"))
                }
                window.close()
            }
        }
        // Onboarding pages, in both appearances.
        NSApp.appearance = nil
        _ = try? MaclovingOnboarding.writeSnapshots(style: ShelfwrightOnboarding.style, to: folder.appendingPathComponent("onboarding")) {
            ShelfwrightOnboarding.pages(model: model)
        }
        model.selection = []
        model.place = .all
        NSApp.appearance = nil
    }
}
#endif
