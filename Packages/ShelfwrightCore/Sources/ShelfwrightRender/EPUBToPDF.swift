import AppKit
import ShelfwrightCore

/// EPUB to PDF: each content document is laid out with the AppKit text system (from its XHTML and
/// CSS), paginated onto pages with a page number, each chapter starting on a new page, after a cover
/// page. The PDF gets the book's details and an outline from its contents.
@MainActor
public enum EPUBToPDF {
    public struct Options: Sendable {
        public var pageSize = CGSize(width: 396, height: 612)   // 5.5 × 8.5 in
        public var margins = NSEdgeInsets(top: 54, left: 48, bottom: 60, right: 48)
        public init() {}
    }

    public static func pdf(from url: URL, metadata: BookMetadata, cover: Data?, options: Options = Options(),
                           progress: ((Double) -> Void)? = nil) async throws -> Data {
        let book = try EPUBBook(url: url)
        if let p = book.protection { throw EPUBError.protected(p) }
        let fm = FileManager.default
        let workspace = fm.temporaryDirectory.appendingPathComponent("shelfwright-pdf-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workspace) }
        for entry in book.archive.entries where !entry.isDirectory {
            let target = workspace.appendingPathComponent(entry.path)
            guard target.path.hasPrefix(workspace.path) else { continue }   // no paths outside the workspace
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try book.archive.read(entry).write(to: target)
        }

        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: options.pageSize)
        let info: [CFString: Any] = [
            kCGPDFContextTitle: metadata.title, kCGPDFContextAuthor: metadata.authors.joined(separator: ", "),
            kCGPDFContextSubject: String(metadata.summary.prefix(500)), kCGPDFContextKeywords: metadata.tags.joined(separator: ", "),
            kCGPDFContextCreator: "Shelfwright",
        ]
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var pageNumber = 0
        var chapterPages: [String: Int] = [:]

        if let cover, let image = NSImage(data: cover), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.beginPage(mediaBox: &mediaBox)
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            let scale = min(options.pageSize.width / w, options.pageSize.height / h)
            let rect = CGRect(x: (options.pageSize.width - w * scale) / 2, y: (options.pageSize.height - h * scale) / 2, width: w * scale, height: h * scale)
            ctx.draw(cg, in: rect)
            ctx.endPage()
            pageNumber += 1
        }

        let content = CGRect(x: options.margins.left, y: options.margins.top,
                             width: options.pageSize.width - options.margins.left - options.margins.right,
                             height: options.pageSize.height - options.margins.top - options.margins.bottom)
        let order = book.readingOrder
        for (index, item) in order.enumerated() {
            progress?(Double(index) / Double(max(1, order.count)))
            await Task.yield()
            let fileURL = workspace.appendingPathComponent(item.path)
            guard var html = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            // No network: drop remote resources before the HTML importer sees them.
            html = html.replacingOccurrences(of: #"(src|href)\s*=\s*["']https?://[^"']*["']"#, with: "$1=\"\"", options: [.regularExpression, .caseInsensitive])
            // Skip a cover page; the cover is already drawn.
            if cover != nil, index == 0, html.range(of: "<p", options: .caseInsensitive) == nil, html.contains("<svg") || html.contains("<img") { continue }
            let readOptions: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
                .baseURL: fileURL,
                NSAttributedString.DocumentReadingOptionKey(rawValue: "ReadAccessURL"): workspace,
            ]
            guard let text = try? NSMutableAttributedString(data: Data(html.utf8), options: readOptions, documentAttributes: nil),
                  text.length > 0 else { continue }
            fitAttachments(text, into: content.size)
            let storage = NSTextStorage(attributedString: text)
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            chapterPages[item.path] = pageNumber
            var containers: [NSTextContainer] = []
            while containers.count < 5000 {
                let container = NSTextContainer(size: content.size)
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                containers.append(container)
                let range: NSRange = layout.glyphRange(for: container)
                let total: Int = layout.numberOfGlyphs
                if range.length == 0 || NSMaxRange(range) >= total { break }
            }
            for container in containers {
                let range = layout.glyphRange(for: container)
                guard range.length > 0 else { continue }
                ctx.beginPage(mediaBox: &mediaBox)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: options.pageSize.height)
                ctx.scaleBy(x: 1, y: -1)
                let graphics = NSGraphicsContext(cgContext: ctx, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                layout.drawBackground(forGlyphRange: range, at: content.origin)
                layout.drawGlyphs(forGlyphRange: range, at: content.origin)
                pageNumber += 1
                let number = NSAttributedString(string: "\(pageNumber)", attributes: [
                    .font: NSFont(name: "Georgia", size: 9) ?? NSFont.systemFont(ofSize: 9),
                    .foregroundColor: NSColor(white: 0.35, alpha: 1),
                ])
                let size = number.size()
                number.draw(at: CGPoint(x: (options.pageSize.width - size.width) / 2, y: options.pageSize.height - options.margins.bottom / 2 - size.height / 2))
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
                ctx.endPage()
            }
        }
        // The outline (bookmarks) from the book's contents, written by Core Graphics.
        func outline(_ entries: [TOCEntry]) -> [[String: Any]] {
            entries.compactMap { entry -> [String: Any]? in
                let path = String(entry.href.split(separator: "#").first ?? "")
                let children = outline(entry.children)
                guard let page = chapterPages[path] else { return children.isEmpty ? nil : [kCGPDFOutlineTitle as String: entry.title, kCGPDFOutlineChildren as String: children] }
                var item: [String: Any] = [kCGPDFOutlineTitle as String: entry.title, kCGPDFOutlineDestination as String: NSNumber(value: page + 1)]
                if !children.isEmpty { item[kCGPDFOutlineChildren as String] = children }
                return item
            }
        }
        let items = outline(book.toc)
        if !items.isEmpty {
            CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren as String: items] as CFDictionary)
        }
        ctx.closePDF()
        progress?(1)
        return pdfData as Data
    }

    /// Scales images down to fit the page.
    static func fitAttachments(_ text: NSMutableAttributedString, into size: CGSize) {
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            var bounds = attachment.bounds
            if bounds.size == .zero, let image = attachment.image { bounds.size = image.size }
            if bounds.size == .zero, let data = attachment.fileWrapper?.regularFileContents, let image = NSImage(data: data) {
                bounds.size = image.size
            }
            guard bounds.width > 0, bounds.height > 0 else { return }
            let scale = min(1, size.width / bounds.width, (size.height - 20) / bounds.height)
            if scale < 1 {
                attachment.bounds = CGRect(x: 0, y: 0, width: bounds.width * scale, height: bounds.height * scale)
            }
        }
    }
}
