import Foundation

/// "Tidy this EPUB": fixes the common faults that make strict readers (Kobo, Apple Books, older
/// Adobe-based devices, Send to Kindle) refuse or misread a book. Never touches DRM-protected books.
public enum EPUBTidy {
    public struct Report: Sendable, Equatable {
        public var fixes: [String] = []
        public var isClean: Bool { fixes.isEmpty }
    }

    public static func tidy(_ data: Data) throws -> (data: Data, report: Report) {
        var archive = try ZipArchive(data: data)
        var report = Report()
        var files: [String: Data] = [:]
        var order: [String] = []
        for entry in archive.entries where !entry.isDirectory {
            guard let content = try? archive.read(entry) else {
                report.fixes.append("Removed the damaged file \(entry.path).")
                continue
            }
            if files[entry.path] == nil { order.append(entry.path) }
            files[entry.path] = content
        }

        // 1. mimetype: present, exact, first and stored.
        let mimetype = Data("application/epub+zip".utf8)
        if files["mimetype"] != mimetype {
            report.fixes.append(files["mimetype"] == nil ? "Added the missing mimetype file." : "Corrected the mimetype file.")
        } else if archive.entries.first?.path != "mimetype" || archive.entries.first?.method != 0 {
            report.fixes.append("Moved the mimetype file to the start, uncompressed.")
        }
        files["mimetype"] = mimetype
        order.removeAll { $0 == "mimetype" }

        // 2. container.xml pointing at a real package document.
        var opfPath: String?
        if let container = files["META-INF/container.xml"], let doc = try? XML.document(container, tidy: true),
           let full = doc.rootElement()?.descendants(named: "rootfile").first?.attr("full-path"),
           files[full.removingPercentEncoding ?? full] != nil {
            opfPath = full.removingPercentEncoding ?? full
        } else if let found = order.first(where: { $0.lowercased().hasSuffix(".opf") }) {
            opfPath = found
            report.fixes.append("Rebuilt META-INF/container.xml.")
            files["META-INF/container.xml"] = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="\(found.xmlEscaped)" media-type="application/oebps-package+xml"/></rootfiles></container>
            """.utf8)
            if !order.contains("META-INF/container.xml") { order.insert("META-INF/container.xml", at: 0) }
        }
        guard let opfPath, let opfData = files[opfPath] else { throw EPUBError.missingContainer }
        if EPUBBook.detectProtection(archive) != nil { throw EPUBError.protected(EPUBBook.detectProtection(archive)!) }

        // 3. The package document must parse.
        let opf: XMLDocument
        if let strict = try? XMLDocument(data: opfData, options: [.nodePreserveWhitespace, XML.safe]) {
            opf = strict
        } else {
            opf = try XMLDocument(data: opfData, options: [.documentTidyXML, XML.safe])
            report.fixes.append("Repaired the package document's XML.")
        }
        guard let package = opf.rootElement() else { throw EPUBError.invalidPackage("empty") }
        let base = BookPath.directory(of: opfPath)
        let version = package.attr("version") ?? "2.0"
        let isEPUB3 = version.hasPrefix("3")
        if package.attr("version") == nil {
            package.addAttribute(XMLNode.attribute(withName: "version", stringValue: "2.0") as! XMLNode)
            report.fixes.append("Added the missing package version.")
        }
        let manifest = package.child(named: "manifest") ?? {
            let m = XMLElement(name: "manifest")
            package.addChild(m)
            return m
        }()
        let spine = package.child(named: "spine") ?? {
            let s = XMLElement(name: "spine")
            package.addChild(s)
            return s
        }()
        let metadata = package.child(named: "metadata") ?? {
            let m = XMLElement(name: "metadata")
            package.insertChild(m, at: 0)
            return m
        }()

        // 4. Manifest items: unique ids, files exist, correct media types.
        var ids = Set<String>()
        var listed = Set<String>()
        for item in manifest.children(named: "item") {
            guard let href = item.attr("href") else {
                manifest.removeChild(at: item.index)
                continue
            }
            let path = BookPath.resolve(href, relativeTo: base).path
            if files[path] == nil {
                if let match = files.keys.first(where: { $0.lowercased() == path.lowercased() }) {
                    item.attribute(forName: "href")?.stringValue = BookPath.relative(match, fromDirectory: base)
                    report.fixes.append("Fixed the letter case of a link to \(match).")
                    listed.insert(match)
                } else {
                    manifest.removeChild(at: item.index)
                    report.fixes.append("Removed a listing for the missing file \(path).")
                    continue
                }
            } else {
                listed.insert(path)
            }
            var id = item.attr("id") ?? ""
            if id.isEmpty || ids.contains(id) {
                let newID = "sw-item-\(ids.count)"
                if id.isEmpty { item.addAttribute(XMLNode.attribute(withName: "id", stringValue: newID) as! XMLNode) } else { item.attribute(forName: "id")?.stringValue = newID }
                report.fixes.append("Gave a manifest item a unique id.")
                id = newID
            }
            ids.insert(id)
            let expected = MediaType.guess(path)
            let declared = item.attr("media-type") ?? ""
            let fixable: Set<String> = ["application/xhtml+xml", "text/css", "image/jpeg", "image/png", "image/gif", "image/svg+xml", "application/x-dtbncx+xml"]
            if declared != expected, fixable.contains(expected), !(declared == "text/html" && false) {
                if declared.isEmpty { item.addAttribute(XMLNode.attribute(withName: "media-type", stringValue: expected) as! XMLNode) } else { item.attribute(forName: "media-type")?.stringValue = expected }
                report.fixes.append("Corrected the media type of \((path as NSString).lastPathComponent) to \(expected).")
            }
        }

        // 5. Files in the archive that the manifest doesn't list.
        let skip: Set<String> = ["mimetype", opfPath]
        for path in order where !listed.contains(path) && !skip.contains(path) && !path.hasPrefix("META-INF/") {
            let type = MediaType.guess(path)
            guard type != "application/octet-stream", !path.hasPrefix("__MACOSX"), !(path as NSString).lastPathComponent.hasPrefix(".") else { continue }
            let item = XMLElement(name: "item")
            var n = ids.count
            while ids.contains("sw-added-\(n)") { n += 1 }
            ids.insert("sw-added-\(n)")
            item.setAttributesWith(["id": "sw-added-\(n)", "href": BookPath.relative(path, fromDirectory: base), "media-type": type])
            manifest.addChild(item)
            report.fixes.append("Listed \((path as NSString).lastPathComponent), which was in the book but not in its manifest.")
        }

        // 6. Content documents must be well-formed XHTML.
        let items = manifest.children(named: "item")
        for item in items where (item.attr("media-type") ?? "") == "application/xhtml+xml" {
            let path = BookPath.resolve(item.attr("href") ?? "", relativeTo: base).path
            guard let content = files[path] else { continue }
            if (try? XMLDocument(data: content, options: [XML.safe])) != nil { continue }
            if let repaired = try? XMLDocument(data: content, options: [.documentTidyHTML, XML.safe]), let root = repaired.rootElement() {
                if root.namespaces?.contains(where: { $0.stringValue == "http://www.w3.org/1999/xhtml" }) != true {
                    root.addNamespace(XMLNode.namespace(withName: "", stringValue: "http://www.w3.org/1999/xhtml") as! XMLNode)
                }
                var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + root.xmlString(options: [.nodeCompactEmptyElement])
                xml = xml.replacingOccurrences(of: "<html>", with: "<html xmlns=\"http://www.w3.org/1999/xhtml\">")
                files[path] = Data(xml.utf8)
                report.fixes.append("Repaired broken markup in \((path as NSString).lastPathComponent).")
            }
        }

        // 7. Spine: every itemref points at a manifest item; not empty.
        let manifestIDs = Set(items.compactMap { $0.attr("id") })
        for ref in spine.children(named: "itemref") where !manifestIDs.contains(ref.attr("idref") ?? "") {
            spine.removeChild(at: ref.index)
            report.fixes.append("Removed a reading-order entry for a missing item.")
        }
        if spine.children(named: "itemref").isEmpty {
            for item in items where (item.attr("media-type") ?? "") == "application/xhtml+xml" && !(item.attr("properties") ?? "").contains("nav") {
                let ref = XMLElement(name: "itemref")
                ref.setAttributesWith(["idref": item.attr("id") ?? ""])
                spine.addChild(ref)
            }
            report.fixes.append("Rebuilt the empty reading order.")
        }

        // 8. Required metadata: title, identifier (matching unique-identifier), language.
        let dc = "http://purl.org/dc/elements/1.1/"
        if metadata.namespaces?.contains(where: { $0.name == "dc" }) != true, package.namespaces?.contains(where: { $0.name == "dc" }) != true {
            metadata.addNamespace(XMLNode.namespace(withName: "dc", stringValue: dc) as! XMLNode)
        }
        func addDC(_ name: String, _ value: String, id: String? = nil) {
            let e = XMLElement(name: "dc:\(name)", uri: dc)
            e.stringValue = value
            if let id { e.addAttribute(XMLNode.attribute(withName: "id", stringValue: id) as! XMLNode) }
            metadata.addChild(e)
        }
        if metadata.children(named: "title").allSatisfy({ $0.text.isEmpty }) {
            addDC("title", "Untitled")
            report.fixes.append("Added a missing title.")
        }
        if metadata.children(named: "language").allSatisfy({ $0.text.isEmpty }) {
            let lang = guessLanguage(files: files, items: items, base: base)
            addDC("language", lang)
            report.fixes.append("Added the missing language (\(lang)).")
        }
        let uniqueID = package.attr("unique-identifier")
        let identifiers = metadata.children(named: "identifier")
        if uniqueID == nil || !identifiers.contains(where: { $0.attr("id") == uniqueID }) {
            if let first = identifiers.first, let firstID = first.attr("id") {
                if uniqueID == nil { package.addAttribute(XMLNode.attribute(withName: "unique-identifier", stringValue: firstID) as! XMLNode) } else { package.attribute(forName: "unique-identifier")?.stringValue = firstID }
            } else {
                let id = uniqueID ?? "sw-uid"
                addDC("identifier", "urn:uuid:" + UUID().uuidString.lowercased(), id: id)
                if uniqueID == nil { package.addAttribute(XMLNode.attribute(withName: "unique-identifier", stringValue: id) as! XMLNode) }
            }
            report.fixes.append("Fixed the book's unique identifier.")
        }
        if isEPUB3, !metadata.children(named: "meta").contains(where: { $0.attr("property") == "dcterms:modified" }) {
            let e = XMLElement(name: "meta")
            e.addAttribute(XMLNode.attribute(withName: "property", stringValue: "dcterms:modified") as! XMLNode)
            e.stringValue = String(ISO8601DateFormatter().string(from: Date()))
            metadata.addChild(e)
            report.fixes.append("Added the required modification date.")
        }

        // 9. Navigation: EPUB 3 needs a nav document; keep an NCX for older readers.
        let tocEntries: [TOCEntry] = {
            if let nav = items.first(where: { ($0.attr("properties") ?? "").contains("nav") }),
               let data = files[BookPath.resolve(nav.attr("href") ?? "", relativeTo: base).path] {
                return NavParser.parseNav(data, path: BookPath.resolve(nav.attr("href") ?? "", relativeTo: base).path)
            }
            if let ncx = items.first(where: { $0.attr("media-type") == "application/x-dtbncx+xml" }),
               let data = files[BookPath.resolve(ncx.attr("href") ?? "", relativeTo: base).path] {
                return NavParser.parseNCX(data, path: BookPath.resolve(ncx.attr("href") ?? "", relativeTo: base).path)
            }
            return []
        }()
        let fallbackTOC: [TOCEntry] = spine.children(named: "itemref").enumerated().compactMap { i, ref in
            guard let item = items.first(where: { $0.attr("id") == ref.attr("idref") }) else { return nil }
            return TOCEntry(title: "Section \(i + 1)", href: BookPath.resolve(item.attr("href") ?? "", relativeTo: base).path)
        }
        let contents = tocEntries.isEmpty ? fallbackTOC : tocEntries
        func relativize(_ entries: [TOCEntry]) -> [TOCEntry] {
            entries.map { e in
                let parts = e.href.split(separator: "#", maxSplits: 1).map(String.init)
                let rel = BookPath.relative(parts.first ?? "", fromDirectory: base) + (parts.count > 1 ? "#" + parts[1] : "")
                return TOCEntry(title: e.title, href: rel, children: relativize(e.children))
            }
        }
        if isEPUB3, !items.contains(where: { ($0.attr("properties") ?? "").contains("nav") }) {
            let navPath = (base.isEmpty ? "" : base + "/") + "sw-nav.xhtml"
            let title = metadata.child(named: "title")?.text ?? ""
            files[navPath] = Data(EPUBBuilder.navDocument(relativize(contents), title: title, language: "en").replacingOccurrences(of: "%23", with: "#").utf8)
            let item = XMLElement(name: "item")
            item.setAttributesWith(["id": "sw-nav", "href": "sw-nav.xhtml", "media-type": "application/xhtml+xml", "properties": "nav"])
            manifest.addChild(item)
            order.append(navPath)
            report.fixes.append("Added the navigation document EPUB 3 requires.")
        }
        if !items.contains(where: { $0.attr("media-type") == "application/x-dtbncx+xml" }) {
            let ncxPath = (base.isEmpty ? "" : base + "/") + "sw-toc.ncx"
            let uid = identifiers.first?.text ?? "urn:uuid:" + UUID().uuidString
            files[ncxPath] = Data(EPUBBuilder.ncxDocument(relativize(contents), title: metadata.child(named: "title")?.text ?? "", identifier: uid).utf8)
            let item = XMLElement(name: "item")
            item.setAttributesWith(["id": "sw-ncx", "href": "sw-toc.ncx", "media-type": "application/x-dtbncx+xml"])
            manifest.addChild(item)
            if spine.attr("toc") == nil { spine.addAttribute(XMLNode.attribute(withName: "toc", stringValue: "sw-ncx") as! XMLNode) } else { spine.attribute(forName: "toc")?.stringValue = "sw-ncx" }
            order.append(ncxPath)
            report.fixes.append("Added a table of contents for older readers (NCX).")
        } else if spine.attr("toc") == nil, let ncx = items.first(where: { $0.attr("media-type") == "application/x-dtbncx+xml" }), let id = ncx.attr("id") {
            spine.addAttribute(XMLNode.attribute(withName: "toc", stringValue: id) as! XMLNode)
            report.fixes.append("Linked the reading order to its table of contents.")
        }

        // 10. Cover marked for readers that look for it.
        let hasCoverProperty = items.contains { ($0.attr("properties") ?? "").contains("cover-image") }
        let hasCoverMeta = metadata.children(named: "meta").contains { $0.attr("name") == "cover" }
        if !hasCoverMeta || (isEPUB3 && !hasCoverProperty) {
            let candidate = items.first(where: { ($0.attr("properties") ?? "").contains("cover-image") })
                ?? items.first(where: { ($0.attr("media-type") ?? "").hasPrefix("image/") && (($0.attr("id") ?? "") + ($0.attr("href") ?? "")).lowercased().contains("cover") })
            if let candidate, let id = candidate.attr("id") {
                if !hasCoverMeta {
                    let meta = XMLElement(name: "meta")
                    meta.setAttributesWith(["name": "cover", "content": id])
                    metadata.addChild(meta)
                }
                if isEPUB3 && !hasCoverProperty {
                    candidate.addAttribute(XMLNode.attribute(withName: "properties", stringValue: "cover-image") as! XMLNode)
                }
                report.fixes.append("Marked the cover image so readers show it.")
            }
        }

        // Remove junk files.
        for path in order where path.hasPrefix("__MACOSX/") || (path as NSString).lastPathComponent == ".DS_Store" || (path as NSString).lastPathComponent == "Thumbs.db" {
            files[path] = nil
            report.fixes.append("Removed the stray file \(path).")
        }

        files[opfPath] = opf.xmlData(options: [.nodeCompactEmptyElement])
        var writer = ZipWriter()
        try writer.add("mimetype", data: mimetype, compress: false)
        var written = Set(["mimetype"])
        for path in ["META-INF/container.xml"] + order where !written.contains(path) {
            guard let content = files[path] else { continue }
            try writer.add(path, data: content, compress: !EPUBWriter.isPrecompressed(path))
            written.insert(path)
        }
        for (path, content) in files.sorted(by: { $0.key < $1.key }) where !written.contains(path) {
            try writer.add(path, data: content, compress: !EPUBWriter.isPrecompressed(path))
        }
        _ = archive
        archive = try ZipArchive(data: writer.finish())
        return (archive.data, report)
    }

    static func guessLanguage(files: [String: Data], items: [XMLElement], base: String) -> String {
        for item in items where (item.attr("media-type") ?? "") == "application/xhtml+xml" {
            let path = BookPath.resolve(item.attr("href") ?? "", relativeTo: base).path
            guard let data = files[path] else { continue }
            let head = String(decoding: data.prefix(2048), as: UTF8.self)
            if let r = head.range(of: #"(?:xml:)?lang="([A-Za-z-]{2,10})""#, options: .regularExpression) {
                let attr = String(head[r])
                if let q = attr.range(of: "\"") { return String(attr[q.upperBound...].dropLast()) }
            }
        }
        return "en"
    }
}
