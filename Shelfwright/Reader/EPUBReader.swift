import AppKit
import ShelfwrightCore
import SwiftUI
import WebKit

// MARK: - Settings

enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case paper, sepia, dusk, night
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var background: String { ["paper": "#FBF8F1", "sepia": "#F1E6D0", "dusk": "#2B2B2E", "night": "#111213"][rawValue]! }
    var text: String { ["paper": "#1E2326", "sepia": "#3B2F22", "dusk": "#DAD4C8", "night": "#BDB6AA"][rawValue]! }
    var link: String { ["paper": "#8E2B25", "sepia": "#7E3020", "dusk": "#E58B7F", "night": "#D9786C"][rawValue]! }
    var highlight: String { ["paper": "rgba(226,184,102,0.45)", "sepia": "rgba(205,150,60,0.4)", "dusk": "rgba(217,164,67,0.38)", "night": "rgba(217,164,67,0.32)"][rawValue]! }
    var find: String { ["paper": "rgba(47,107,102,0.3)", "sepia": "rgba(47,107,102,0.3)", "dusk": "rgba(125,189,181,0.35)", "night": "rgba(125,189,181,0.3)"][rawValue]! }
    var selection: String { ["paper": "rgba(142,43,37,0.2)", "sepia": "rgba(126,48,32,0.2)", "dusk": "rgba(229,139,127,0.3)", "night": "rgba(217,120,108,0.3)"][rawValue]! }
    var isDark: Bool { self == .dusk || self == .night }
    var chrome: Color { Color(nsColor: NSColor(hex: UInt32(background.dropFirst(), radix: 16)!)) }
    var ink: Color { Color(nsColor: NSColor(hex: UInt32(text.dropFirst(), radix: 16)!)) }
}

enum ReaderFont: String, Codable, CaseIterable, Identifiable {
    case book, garamond, charter, newYork, georgia, avenir, jost
    var id: String { rawValue }
    var title: String {
        switch self {
        case .book: "Book's own"
        case .garamond: "EB Garamond"
        case .charter: "Charter"
        case .newYork: "New York"
        case .georgia: "Georgia"
        case .avenir: "Avenir Next"
        case .jost: "Jost"
        }
    }
    var css: String {
        switch self {
        case .book: ""
        case .garamond: "'EB Garamond', serif"
        case .charter: "Charter, 'Iowan Old Style', serif"
        case .newYork: "ui-serif, 'New York', serif"
        case .georgia: "Georgia, serif"
        case .avenir: "'Avenir Next', 'Helvetica Neue', sans-serif"
        case .jost: "'Jost', sans-serif"
        }
    }
}

struct ReaderSettings: Codable, Equatable {
    enum LayoutMode: String, Codable { case paged, scroll }
    var theme: ReaderTheme = .paper
    var font: ReaderFont = .book
    var fontSize = 100
    var margin = 1            // 0 narrow, 1 normal, 2 wide
    var lineSpacing = 1.45
    var layout: LayoutMode = .paged
    var followsAppearance = true

    static func load() -> ReaderSettings {
        guard let data = Prefs.defaults.data(forKey: Prefs.Key.readerSettings),
              let s = try? JSONDecoder().decode(ReaderSettings.self, from: data) else { return ReaderSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { Prefs.defaults.set(data, forKey: Prefs.Key.readerSettings) }
    }

    func effectiveTheme(dark: Bool) -> ReaderTheme {
        guard followsAppearance else { return theme }
        if dark && !theme.isDark { return .dusk }
        if !dark && theme.isDark { return .paper }
        return theme
    }

    func json(dark: Bool) -> [String: Any] {
        let t = effectiveTheme(dark: dark)
        let margins = [24, 48, 88][max(0, min(2, margin))]
        return [
            "background": t.background, "text": t.text, "link": t.link, "highlight": t.highlight, "find": t.find,
            "selection": t.selection, "dark": t.isDark, "font": font.css, "fontSize": fontSize, "lineHeight": lineSpacing,
            "margin": margins, "verticalMargin": 44, "layout": layout.rawValue,
            "extraCSS": """
            @font-face { font-family: 'EB Garamond'; src: url('swbook://app/fonts/EBGaramond-Variable.ttf'); font-weight: 400 800; font-style: normal; }
            @font-face { font-family: 'EB Garamond'; src: url('swbook://app/fonts/EBGaramond-Italic-Variable.ttf'); font-weight: 400 800; font-style: italic; }
            @font-face { font-family: 'Jost'; src: url('swbook://app/fonts/Jost-Variable.ttf'); font-weight: 100 900; font-style: normal; }
            @font-face { font-family: 'Jost'; src: url('swbook://app/fonts/Jost-Italic-Variable.ttf'); font-weight: 100 900; font-style: italic; }
            """,
        ]
    }
}

// MARK: - Model

struct BookSearchHit: Identifiable, Hashable {
    let id = UUID()
    let spine: Int
    let offset: Int
    let before: String
    let match: String
    let after: String
}

@MainActor
@Observable
final class EPUBReaderModel {
    let bookID: BookID
    private(set) var book: Book
    private(set) var epub: EPUBBook?
    private(set) var spine: [ManifestItem] = []
    private(set) var texts: [String] = [] {
        didSet {
            // Counting characters goes through the whole book; page turns only need the totals.
            textLengths = texts.map { max(1, $0.count) }
            totalLength = textLengths.reduce(0, +)
        }
    }
    private var textLengths: [Int] = []
    private var totalLength = 0
    private(set) var loadError: String?
    private(set) var current = 0
    private(set) var offset = 0
    private(set) var isReady = false
    /// What the web view last reported (for diagnostics).
    var navigationLog: [String] = []
    private(set) var page = 0
    private(set) var pages = 1
    private(set) var chapterLength = 1
    private(set) var annotations: [Annotation] = []
    var settings = ReaderSettings.load() {
        didSet {
            settings.save()
            applySettings()
        }
    }
    var selection: (start: Int, end: Int, text: String)?
    var searchQuery = ""
    private(set) var searchHits: [BookSearchHit] = []
    private(set) var searching = false
    var sidebar: SidebarTab? = nil
    var editingNote: Annotation.ID?
    var isDark = false

    enum SidebarTab: String, CaseIterable { case contents, bookmarks, highlights, search }

    /// The most recently opened reader (for the Debug journeys).
    static var current: EPUBReaderModel?
    weak var webView: WKWebView?
    let schemeHandler = BookSchemeHandler()
    private weak var app: AppModel?
    private var pendingOffset = 0
    private var needsLoad = false

    /// Called when the page view exists; loads the chapter the book opened at, if it's waiting.
    func attach(_ view: WKWebView) {
        webView = view
        if needsLoad { load(spine: current, offset: pendingOffset, fragment: pendingFragment) }
    }
    private var pendingFragment: String?
    private var saveTask: Task<Void, Never>?

    init(book: Book, app: AppModel) {
        bookID = book.id
        self.book = book
        self.app = app
    }

    var title: String { book.title }
    var toc: [TOCEntry] { epub?.toc ?? [] }

    /// Opens the EPUB (converting MOBI and AZW3 first) and restores the last position.
    func open() async {
        guard let app, let store = app.store else { return }
        do {
            let url = try await sourceEPUB(store: store)
            let epub = try await Task.detached { try EPUBBook(url: url) }.value
            if let p = epub.protection { throw EPUBError.protected(p) }
            self.epub = epub
            spine = epub.readingOrder
            schemeHandler.archive = epub.archive
            texts = await Task.detached { [spine = self.spine] in
                spine.map { item in
                    guard let data = try? epub.archive.read(item.path),
                          let doc = (try? XMLDocument(data: data, options: [.nodePreserveWhitespace, XML.safe])) ?? (try? XMLDocument(data: data, options: [.documentTidyHTML, .nodePreserveWhitespace, XML.safe])),
                          let body = doc.rootElement()?.elements(forName: "body").first ?? (try? doc.nodes(forXPath: "//*[local-name()='body']"))?.first as? XMLElement
                    else { return "" }
                    return body.stringValue ?? ""
                }
            }.value
            annotations = await store.annotations(for: bookID)
            let location = await store.readingLocation(bookID)
            let start = location.map { min(max(0, $0.spineIndex), max(0, spine.count - 1)) } ?? firstContentIndex()
            load(spine: start, offset: location?.characterOffset ?? 0)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Skips a cover page when starting a book for the first time.
    private func firstContentIndex() -> Int {
        for (i, text) in texts.enumerated() where text.trimmingCharacters(in: .whitespacesAndNewlines).count > 200 { return max(0, i) }
        return 0
    }

    private func sourceEPUB(store: LibraryStore) async throws -> URL {
        if let file = book.file(.epub) {
            let url = store.url(for: file)
            if !file.isManaged { _ = url.startAccessingSecurityScopedResource() }
            return url
        }
        guard let file = book.file(.azw3) ?? book.file(.mobi) else { throw LibraryError.notEPUB }
        let cache = store.locations.conversions.appendingPathComponent("\(book.uuid)-\(file.hash.prefix(12)).epub")
        if FileManager.default.fileExists(atPath: cache.path) { return cache }
        let url = store.url(for: file)
        let scoped = !file.isManaged && url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let metadata = book.metadata
        let data = try await Task.detached { try Converter.convert(url, from: file.format, to: .epub, metadata: metadata, cover: nil) }.value
        try data.write(to: cache, options: .atomic)
        return cache
    }

    // MARK: Navigation

    func load(spine index: Int, offset: Int, fragment: String? = nil) {
        guard spine.indices.contains(index), let webView else {
            current = index
            pendingOffset = offset
            pendingFragment = fragment
            needsLoad = true
            return
        }
        needsLoad = false
        current = index
        pendingOffset = offset
        pendingFragment = fragment
        let path = spine[index].path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        if let url = URL(string: "swbook://book/\(path)") {
            navigationLog.append("load \(url.lastPathComponent)")
            webView.load(URLRequest(url: url))
        } else {
            navigationLog.append("bad url \(path)")
        }
    }

    /// Called by the page script once a chapter has loaded.
    func pageReady() {
        isReady = true
        let highlights = annotations.filter { $0.kind == .highlight && $0.spineIndex == current }
            .map { ["id": $0.id, "start": $0.start, "end": $0.end, "note": !$0.note.isEmpty] as [String: Any] }
        let fragment = pendingFragment
        pendingFragment = nil
        let offset = pendingOffset
        call("sw.setup(settings, offset, highlights)", ["settings": settings.json(dark: isDark), "offset": offset, "highlights": highlights])
        if let fragment {
            call("sw.goToFragment(id)", ["id": fragment])
        }
    }

    func next() {
        Task {
            let moved = await callResult("return sw.next()", [:]) as? Bool ?? false
            if !moved, current + 1 < spine.count { load(spine: current + 1, offset: 0) }
        }
    }

    func previous() {
        Task {
            let moved = await callResult("return sw.prev()", [:]) as? Bool ?? false
            if !moved, current > 0 { load(spine: current - 1, offset: -1) }
        }
    }

    func nextChapter() { if current + 1 < spine.count { load(spine: current + 1, offset: 0) } }
    func previousChapter() { if current > 0 { load(spine: current - 1, offset: 0) } }

    func go(to entry: TOCEntry) {
        let parts = entry.href.split(separator: "#", maxSplits: 1).map(String.init)
        guard let index = spine.firstIndex(where: { $0.path == parts.first }) else { return }
        if index == current, parts.count > 1 {
            call("sw.goToFragment(id)", ["id": parts[1]])
        } else {
            load(spine: index, offset: 0, fragment: parts.count > 1 ? parts[1] : nil)
        }
    }

    func go(to annotation: Annotation) {
        if annotation.spineIndex == current {
            call("sw.goToOffset(o)", ["o": annotation.start])
        } else {
            load(spine: annotation.spineIndex, offset: annotation.start)
        }
    }

    func go(to hit: BookSearchHit) {
        if hit.spine == current {
            call("sw.find(t, n)", ["t": hit.match, "n": hit.offset])
        } else {
            load(spine: hit.spine, offset: hit.offset)
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                call("sw.find(t, n)", ["t": hit.match, "n": hit.offset])
            }
        }
    }

    /// Follows a link clicked in the book.
    func follow(_ href: String) {
        guard let url = URL(string: href) else { return }
        if url.scheme == "swbook" {
            let path = url.path.removingPercentEncoding.map { String($0.dropFirst()) } ?? ""
            if let index = spine.firstIndex(where: { $0.path == path }) {
                if index == current, let f = url.fragment { call("sw.goToFragment(id)", ["id": f]) } else { load(spine: index, offset: 0, fragment: url.fragment) }
            }
        } else if url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
    }

    func relocated(offset: Int, length: Int, page: Int, pages: Int) {
        self.offset = offset
        self.page = page
        self.pages = max(1, pages)
        chapterLength = max(1, length)
        scheduleSave()
    }

    /// Progress through the whole book, by text length.
    var progress: Double {
        guard !texts.isEmpty else { return 0 }
        let total = Double(totalLength)
        let before = Double(textLengths.prefix(current).reduce(0, +))
        let within = Double(min(offset, chapterLength)) / Double(chapterLength) * Double(textLengths[safe: current] ?? 1)
        let atEnd = current == spine.count - 1 && page >= pages - 1
        return atEnd ? 1 : min(1, (before + within) / max(1, total))
    }

    var chapterTitle: String {
        guard spine.indices.contains(current) else { return "" }
        let path = spine[current].path
        var best: String?
        for (entry, _) in toc.flatMap({ $0.flattened }) where entry.href.hasPrefix(path) {
            best = best ?? entry.title
        }
        if best == nil {
            // The nearest earlier contents entry.
            for i in stride(from: current, through: 0, by: -1) {
                if let e = toc.flatMap({ $0.flattened }).first(where: { $0.entry.href.hasPrefix(spine[i].path) }) { best = e.entry.title; break }
            }
        }
        return best ?? ""
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await saveNow()
        }
    }

    func saveNow() async {
        guard let store = app?.store else { return }
        let location = ReadingLocation(spineIndex: current, characterOffset: offset, progress: progress)
        if let updated = try? await store.saveReadingLocation(location, for: bookID) {
            app?.apply([updated])
        }
    }

    // MARK: Settings

    func applySettings() {
        call("sw.settings(s)", ["s": settings.json(dark: isDark)])
    }

    // MARK: Annotations

    var isBookmarked: Bool {
        annotations.contains { $0.kind == .bookmark && $0.spineIndex == current && abs($0.start - offset) < 400 }
    }

    func toggleBookmark() {
        guard let store = app?.store else { return }
        if let existing = annotations.first(where: { $0.kind == .bookmark && $0.spineIndex == current && abs($0.start - offset) < 400 }) {
            Task {
                try? await store.deleteAnnotation(existing.id)
                annotations.removeAll { $0.id == existing.id }
            }
            return
        }
        let snippet = String((texts[safe: current] ?? "").dropFirst(offset).prefix(140)).collapsedWhitespace
        let a = Annotation(bookID: bookID, kind: .bookmark, spineIndex: current, start: offset, end: offset, text: snippet.isEmpty ? chapterTitle : snippet)
        Task {
            if let saved = try? await store.addAnnotation(a) { annotations.append(saved) }
        }
    }

    func highlightSelection(note: String = "") {
        guard let store = app?.store, let sel = selection else { return }
        let a = Annotation(bookID: bookID, kind: .highlight, spineIndex: current, start: sel.start, end: sel.end, text: sel.text.collapsedWhitespace, note: note)
        Task {
            if let saved = try? await store.addAnnotation(a) {
                annotations.append(saved)
                annotations.sort { ($0.spineIndex, $0.start) < ($1.spineIndex, $1.start) }
                refreshHighlights()
                call("sw.clearSelection()", [:])
                selection = nil
                if !note.isEmpty || sidebar == .highlights { editingNote = saved.id }
            }
        }
    }

    func addNoteToSelection() {
        sidebar = .highlights
        highlightSelection(note: " ")
    }

    func updateNote(_ id: Int64, note: String) {
        guard let store = app?.store, let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[i].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = annotations[i]
        Task { try? await store.updateAnnotation(a) }
        refreshHighlights()
    }

    func delete(_ annotation: Annotation) {
        guard let store = app?.store else { return }
        Task {
            try? await store.deleteAnnotation(annotation.id)
            annotations.removeAll { $0.id == annotation.id }
            refreshHighlights()
        }
    }

    private func refreshHighlights() {
        let list = annotations.filter { $0.kind == .highlight && $0.spineIndex == current }
            .map { ["id": $0.id, "start": $0.start, "end": $0.end, "note": !$0.note.isEmpty] as [String: Any] }
        call("sw.highlights(h)", ["h": list])
    }

    // MARK: Search

    func search() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { searchHits = []; return }
        searching = true
        let texts = self.texts
        Task {
            let hits = await Task.detached { () -> [BookSearchHit] in
                var hits: [BookSearchHit] = []
                for (i, text) in texts.enumerated() {
                    let ns = text as NSString
                    var range = NSRange(location: 0, length: ns.length)
                    while hits.count < 500 {
                        let found = ns.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: range)
                        guard found.location != NSNotFound else { break }
                        let beforeStart = max(0, found.location - 50)
                        let afterEnd = min(ns.length, found.location + found.length + 70)
                        hits.append(BookSearchHit(
                            spine: i, offset: found.location,
                            before: ns.substring(with: NSRange(location: beforeStart, length: found.location - beforeStart)).collapsedWhitespace,
                            match: ns.substring(with: found),
                            after: ns.substring(with: NSRange(location: found.location + found.length, length: afterEnd - found.location - found.length)).collapsedWhitespace
                        ))
                        range = NSRange(location: found.location + max(1, found.length), length: ns.length - found.location - max(1, found.length))
                    }
                }
                return hits
            }.value
            searchHits = hits
            searching = false
        }
    }

    // MARK: JavaScript

    func call(_ body: String, _ arguments: [String: Any]) {
        guard let webView else { return }
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .defaultClient) { _ in }
    }

    func callResult(_ body: String, _ arguments: [String: Any]) async -> Any? {
        guard let webView else { return nil }
        return try? await webView.callAsyncJavaScript(body, arguments: arguments, contentWorld: .defaultClient)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension String {
    var collapsedWhitespace: String { split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
}

// MARK: - Serving the book to the web view

/// Serves the book's files (swbook://book/…) and Shelfwright's fonts (swbook://app/fonts/…).
/// Nothing is ever loaded from the network.
final class BookSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    var archive: ZipArchive?

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var data: Data?
        var mime = "application/octet-stream"
        let path = String((url.path.removingPercentEncoding ?? url.path).dropFirst())
        if url.host == "app" {
            let name = (path as NSString).lastPathComponent
            if let resource = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension) {
                data = try? Data(contentsOf: resource)
                mime = "font/ttf"
            }
        } else if let archive {
            data = try? archive.read(path)
            mime = MediaType.guess(path)
            // Strict XHTML that doesn't parse would show an error page; serve it as HTML instead.
            if mime == "application/xhtml+xml", let d = data, (try? XMLDocument(data: d, options: [XML.safe])) == nil { mime = "text/html" }
        }
        guard let data else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: mime.hasPrefix("text") || mime.contains("xml") ? "utf-8" : nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// The web view for the book's pages only: content scripts off, no network, no persistent storage.
final class ReaderWebView: WKWebView {
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override var acceptsFirstResponder: Bool { true }
}

struct EPUBPageView: NSViewRepresentable {
    let model: EPUBReaderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> ReaderWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(model.schemeHandler, forURLScheme: "swbook")
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        config.preferences.isElementFullscreenEnabled = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let controller = config.userContentController
        if let url = Bundle.main.url(forResource: "reader", withExtension: "js"), let js = try? String(contentsOf: url, encoding: .utf8) {
            controller.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        for name in ["ready", "relocated", "selection", "link", "highlight", "turn"] {
            controller.add(context.coordinator, contentWorld: .defaultClient, name: name)
        }
        let view = ReaderWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        view.onKey = { [weak model] event in
            guard let model else { return false }
            switch event.keyCode {
            case 124, 121: model.next(); return true                       // → page down
            case 123, 116: model.previous(); return true                   // ← page up
            case 49:                                                       // space
                if event.modifierFlags.contains(.shift) { model.previous() } else { model.next() }
                return true
            default: return false
            }
        }
        // Block any network loads outright.
        let rules = #"[{"trigger":{"url-filter":"^(https?|ftp|wss?)://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "shelfwright-no-network", encodedContentRuleList: rules) { list, _ in
            MainActor.assumeIsolated {
                if let list { controller.add(list) }
                // The first chapter waits for the block, or its pictures could still be fetched.
                model.attach(view)
            }
        }
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: ReaderWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: EPUBReaderModel
        weak var view: ReaderWebView?

        init(model: EPUBReaderModel) { self.model = model }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let body = message.body as? [String: Any]
            MainActor.assumeIsolated {
                switch message.name {
                case "ready":
                    model.pageReady()
                    view?.window?.makeFirstResponder(view)
                case "relocated":
                    model.relocated(offset: body?["offset"] as? Int ?? 0, length: body?["length"] as? Int ?? 1,
                                    page: body?["page"] as? Int ?? 0, pages: body?["pages"] as? Int ?? 1)
                case "selection":
                    if let body, let start = body["start"] as? Int, let end = body["end"] as? Int, let text = body["text"] as? String {
                        model.selection = (start, end, text)
                    } else {
                        model.selection = nil
                    }
                case "link":
                    if let href = body?["href"] as? String { model.follow(href) }
                case "highlight":
                    if let id = body?["id"] as? Int {
                        model.sidebar = .highlights
                        model.editingNote = Int64(id)
                    }
                case "turn":
                    if (body?["direction"] as? Int ?? 1) < 0 { model.previous() } else { model.next() }
                default: break
                }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            MainActor.assumeIsolated { model.navigationLog.append("provisional failure: \(error.localizedDescription)") }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            MainActor.assumeIsolated { model.navigationLog.append("failure: \(error.localizedDescription)") }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated { model.navigationLog.append("finished") }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            MainActor.assumeIsolated { model.navigationLog.append("web content process ended") }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Only Shelfwright's own chapter loads; links go through the reader so the position is kept.
            guard let url = action.request.url, url.scheme == "swbook" else { return .cancel }
            return action.navigationType == .other ? .allow : .cancel
        }
    }
}
