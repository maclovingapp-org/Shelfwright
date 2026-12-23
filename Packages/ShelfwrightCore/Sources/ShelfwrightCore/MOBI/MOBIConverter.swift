import Foundation

/// MOBI and AZW3 (KF8) to EPUB. Keeps the text, images, fonts, styles, contents and details.
public enum MOBIConverter {
    public static func epub(from file: MOBIFile) throws -> Data {
        if file.isProtected { throw MOBIError.protected }
        var builder = EPUBBuilder(metadata: file.metadata, identifier: nil)
        builder.cover = file.coverData()
        if let kf8 = file.kf8 {
            try convertKF8(file, kf8, into: &builder)
        } else if let mobi6 = file.mobi6 {
            try convertMOBI6(file, mobi6, into: &builder)
        }
        return try builder.build()
    }

    public static func epub(from url: URL) throws -> Data {
        try epub(from: MOBIFile(url: url))
    }

    // MARK: Resources

    struct Resources {
        var byNumber: [Int: (path: String, data: Data)] = [:]   // 1-based, as in kindle:embed and recindex
    }

    static func collectResources(_ file: MOBIFile, _ h: MOBIHeader) -> Resources {
        var resources = Resources()
        let base = file.resourceBase(h)
        guard base > 0 else { return resources }
        let stops: Set<String> = ["FLIS", "FCIS", "FDST", "DATP", "BOUN", "SRCS", "CMET", "AUDI", "VIDE", "INDX", "\u{E9}\u{8E}\r\n"]
        var i = base
        var n = 1
        while i < file.db.count {
            let rec = file.db.record(i)
            let magic = rec.ascii(0, 4)
            if stops.contains(magic) || rec.prefix(4) == Data([0xE9, 0x8E, 0x0D, 0x0A]) {
                if magic != "FDST" && magic != "DATP" && magic != "INDX" { break }
            }
            if let ext = MediaType.imageExtension(for: rec) {
                resources.byNumber[n] = (String(format: "images/image%05d.%@", n, ext), rec)
            } else if magic == "FONT", let font = decodeFont(rec) {
                let ext = font.prefix(4) == Data("OTTO".utf8) ? "otf" : "ttf"
                resources.byNumber[n] = (String(format: "fonts/font%05d.%@", n, ext), font)
            }
            i += 1
            n += 1
        }
        return resources
    }

    /// KF8 FONT records: optionally XOR-obfuscated and zlib-compressed.
    static func decodeFont(_ rec: Data) -> Data? {
        guard rec.count > 24 else { return nil }
        let flags = rec.u32be(8)
        let dataStart = Int(rec.u32be(12))
        let keyLength = Int(rec.u32be(16))
        let keyStart = Int(rec.u32be(20))
        var font = [UInt8](rec.slice(dataStart, rec.count - dataStart))
        if flags & 2 != 0, keyLength > 0 {
            let key = [UInt8](rec.slice(keyStart, keyLength))
            for i in 0..<min(1040, font.count) { font[i] ^= key[i % key.count] }
        }
        if flags & 1 != 0 { return try? Deflate.inflateZlib(Data(font)) }
        return Data(font)
    }

    // MARK: KF8

    static func convertKF8(_ file: MOBIFile, _ h: MOBIHeader, into builder: inout EPUBBuilder) throws {
        let db = file.db
        func index(_ v: Int) -> Int? { v == 0xFFFF_FFFF ? nil : v + h.recordStart }
        let text = [UInt8](try file.text(h))

        var flows: [(Int, Int)] = [(0, text.count)]
        if let fdst = index(h.fdstIndex) {
            let rec = db.record(fdst)
            if rec.ascii(0, 4) == "FDST" {
                let count = Int(rec.u32be(8))
                flows = (0..<count).map { (Int(rec.u32be(12 + $0 * 8)), Int(rec.u32be(16 + $0 * 8))) }
            }
        }
        func flow(_ i: Int) -> [UInt8] {
            guard i < flows.count else { return [] }
            let (s, e) = flows[i]
            return Array(text[min(s, text.count)..<min(max(s, e), text.count)])
        }
        let main = flow(0)

        guard let skelIndex = index(h.skeletonIndex), let fragIndex = index(h.fragmentIndex) else {
            throw MOBIError.corrupt("no skeleton")
        }
        let skeletons = try MOBIIndex(db: db, start: skelIndex)
        let fragments = try MOBIIndex(db: db, start: fragIndex)

        var parts: [[UInt8]] = []
        var partStarts: [Int] = []
        var fragmentPart: [Int] = []
        var fragmentInsert: [Int] = []
        var f = 0
        for skel in skeletons.entries {
            let count = skel.tags[1]?.first ?? 0
            let pos = skel.tags[6] ?? [0, 0]
            let start = pos.first ?? 0, length = pos.count > 1 ? pos[1] : 0
            guard start <= main.count else { break }
            var part = Array(main[start..<min(main.count, start + length)])
            var base = start + length
            for _ in 0..<count where f < fragments.entries.count {
                let frag = fragments.entries[f]
                let insert = Int(frag.name) ?? 0
                let fragLength = (frag.tags[6]?.count ?? 0) > 1 ? frag.tags[6]![1] : 0
                let slice = Array(main[min(base, main.count)..<min(main.count, base + fragLength)])
                let at = max(0, min(part.count, insert - start))
                part.insert(contentsOf: slice, at: at)
                fragmentPart.append(parts.count)
                fragmentInsert.append(insert - start)
                base += fragLength
                f += 1
            }
            parts.append(part)
            partStarts.append(start)
        }
        if parts.isEmpty { parts = [main] }

        let resources = collectResources(file, h)
        for (_, r) in resources.byNumber.sorted(by: { $0.key < $1.key }) {
            builder.resources.append(.init(path: r.path, data: r.data))
        }

        // Flows other than 0 are CSS or SVG.
        var flowPaths: [Int: String] = [:]
        for i in 1..<max(1, flows.count) {
            var css = String(decoding: flow(i), as: UTF8.self)
            if css.hasPrefix("<svg") || css.contains("<svg") {
                flowPaths[i] = String(format: "images/flow%04d.svg", i)
                builder.resources.append(.init(path: flowPaths[i]!, data: Data(css.utf8)))
                continue
            }
            css = rewriteCSS(css, resources: resources)
            flowPaths[i] = String(format: "styles/flow%04d.css", i)
            builder.resources.append(.init(path: flowPaths[i]!, data: Data(css.utf8)))
        }

        // Link targets: kindle:pos:fid links and the NCX's pos_fid values.
        var ncxEntries: [(label: String, depth: Int, fid: Int, off: Int)] = []
        if let ncx = index(h.ncxIndex), let table = try? MOBIIndex(db: db, start: ncx) {
            for e in table.entries {
                let label = e.tags[3].flatMap { table.cncx[$0.first ?? -1] } ?? e.name
                let depth = e.tags[4]?.first ?? 0
                let posFid = e.tags[6] ?? []
                ncxEntries.append((label, depth, posFid.first ?? 0, posFid.count > 1 ? posFid[1] : 0))
            }
        }
        let posPattern = try NSRegularExpression(pattern: "kindle:pos:fid:([0-9A-Va-v]{4}):off:([0-9A-Va-v]{10})")
        var targets: [Int: Set<Int>] = [:]        // part -> offsets
        func target(_ fid: Int, _ off: Int) -> (part: Int, offset: Int)? {
            guard fid < fragmentPart.count else { return nil }
            let part = fragmentPart[fid]
            return (part, min(parts[part].count, max(0, fragmentInsert[fid] + off)))
        }
        for (p, part) in parts.enumerated() {
            let s = String(decoding: part, as: UTF8.self)
            for m in posPattern.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                let ns = s as NSString
                if let fid = Base32.decode(Substring(ns.substring(with: m.range(at: 1)))),
                   let off = Base32.decode(Substring(ns.substring(with: m.range(at: 2)))),
                   let t = target(fid, off) {
                    targets[t.part, default: []].insert(t.offset)
                }
            }
            _ = p
        }
        for e in ncxEntries { if let t = target(e.fid, e.off) { targets[t.part, default: []].insert(t.offset) } }

        // Give each target position an id (reusing an id on the element there).
        var idAt: [Int: [Int: String]] = [:]
        for (p, offsets) in targets {
            var bytes = parts[p]
            for offset in offsets.sorted(by: >) {
                let (newBytes, id) = ensureID(in: bytes, at: offset, fallback: "pos\(p)_\(offset)")
                bytes = newBytes
                idAt[p, default: [:]][offset] = id
            }
            parts[p] = bytes
        }
        func partPath(_ i: Int) -> String { String(format: "text/part%04d.xhtml", i) }

        for (p, part) in parts.enumerated() {
            var s = String(decoding: part, as: UTF8.self)
            s = replace(posPattern, in: s) { groups in
                guard let fid = Base32.decode(Substring(groups[1])), let off = Base32.decode(Substring(groups[2])),
                      let t = target(fid, off), let id = idAt[t.part]?[t.offset] else { return "#" }
                return (t.part == p ? "" : (partPath(t.part) as NSString).lastPathComponent) + "#" + id
            }
            s = replace(try NSRegularExpression(pattern: "kindle:embed:([0-9A-Va-v]{4})(\\?mime=[^\"')]*)?"), in: s) { groups in
                guard let n = Base32.decode(Substring(groups[1])), let r = resources.byNumber[n] else { return "" }
                return "../" + r.path
            }
            s = replace(try NSRegularExpression(pattern: "kindle:flow:([0-9A-Va-v]{4})(\\?mime=[^\"']*)?"), in: s) { groups in
                guard let n = Base32.decode(Substring(groups[1])), let path = flowPaths[n] else { return "" }
                return "../" + path
            }
            s = s.replacingOccurrences(of: #"\s+aid="[^"]*""#, with: "", options: .regularExpression)
            let xhtml = normalizeXHTML(s, title: builder.metadata.title, language: builder.metadata.language)
            let title = firstHeading(xhtml)
            builder.documents.append(.init(path: partPath(p), xhtml: xhtml, title: title))
        }

        builder.toc = buildTOC(ncxEntries.map { e -> (String, Int, String?) in
            guard let t = target(e.fid, e.off) else { return (e.label, e.depth, nil) }
            let id = idAt[t.part]?[t.offset]
            return (e.label, e.depth, partPath(t.part) + (id.map { "#" + $0 } ?? ""))
        })
    }

    static func rewriteCSS(_ css: String, resources: Resources) -> String {
        guard let regex = try? NSRegularExpression(pattern: "kindle:embed:([0-9A-Va-v]{4})(\\?mime=[^\"')]*)?") else { return css }
        return replace(regex, in: css) { groups in
            guard let n = Base32.decode(Substring(groups[1])), let r = resources.byNumber[n] else { return "" }
            return "../" + r.path
        }
    }

    /// Makes sure the element starting at or after `offset` has an id; returns the id.
    static func ensureID(in bytes: [UInt8], at offset: Int, fallback: String) -> ([UInt8], String) {
        var p = min(offset, bytes.count)
        // If the offset is inside a tag, move back to its start.
        var back = p - 1
        while back >= 0, bytes[back] != UInt8(ascii: ">") {
            if bytes[back] == UInt8(ascii: "<") { p = back; break }
            back -= 1
        }
        // Find the next opening tag.
        while p < bytes.count {
            if bytes[p] == UInt8(ascii: "<"), p + 1 < bytes.count, bytes[p + 1] != UInt8(ascii: "/"), bytes[p + 1] != UInt8(ascii: "!"), bytes[p + 1] != UInt8(ascii: "?") { break }
            p += 1
        }
        guard p < bytes.count else { return (bytes, fallback) }
        var end = p
        while end < bytes.count, bytes[end] != UInt8(ascii: ">") { end += 1 }
        let tag = String(decoding: bytes[p..<min(end, bytes.count)], as: UTF8.self)
        if let range = tag.range(of: #"\sid="([^"]+)""#, options: .regularExpression) {
            let id = tag[range].replacingOccurrences(of: #"^\sid=""#, with: "", options: .regularExpression).dropLast()
            return (bytes, String(id))
        }
        // Insert after the tag name.
        var nameEnd = p + 1
        while nameEnd < end, ![UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "/"), UInt8(ascii: ">")].contains(bytes[nameEnd]) { nameEnd += 1 }
        var copy = bytes
        copy.insert(contentsOf: Array(" id=\"\(fallback)\"".utf8), at: nameEnd)
        return (copy, fallback)
    }

    // MARK: MOBI 6

    static func convertMOBI6(_ file: MOBIFile, _ h: MOBIHeader, into builder: inout EPUBBuilder) throws {
        let raw = try file.text(h)
        // Latin-1 keeps one character per byte, so byte offsets (filepos) stay valid while editing.
        var s = String(data: raw, encoding: .isoLatin1) ?? ""
        let resources = collectResources(file, h)
        for (_, r) in resources.byNumber.sorted(by: { $0.key < $1.key }) {
            builder.resources.append(.init(path: r.path, data: r.data))
        }

        var targets = Set<Int>()
        let fileposPattern = try NSRegularExpression(pattern: #"filepos=["']?0*(\d+)["']?"#, options: .caseInsensitive)
        for m in fileposPattern.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
            if let n = Int((s as NSString).substring(with: m.range(at: 1))) { targets.insert(n) }
        }
        var ncx: [(label: String, depth: Int, pos: Int)] = []
        if h.ncxIndex != 0xFFFF_FFFF, let table = try? MOBIIndex(db: file.db, start: h.ncxIndex, encoding: h.encoding) {
            for e in table.entries {
                guard let pos = e.tags[1]?.first else { continue }
                let label = e.tags[3].flatMap { table.cncx[$0.first ?? -1] } ?? e.name
                ncx.append((label, e.tags[4]?.first ?? 0, pos))
                targets.insert(pos)
            }
        }
        let ns = NSMutableString(string: s)
        for pos in targets.sorted(by: >) where pos <= ns.length {
            var p = pos
            let before = ns.substring(to: p)
            if let lt = before.range(of: "<", options: .backwards), let gt = before.range(of: ">", options: .backwards) {
                if lt.lowerBound > gt.lowerBound { p = before.distance(from: before.startIndex, to: lt.lowerBound) }
            } else if let lt = before.range(of: "<", options: .backwards) {
                p = before.distance(from: before.startIndex, to: lt.lowerBound)
            }
            ns.insert("<a id=\"filepos\(pos)\"></a>", at: p)
        }
        s = ns as String
        s = fileposPattern.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "href=\"#filepos$1\"")
        s = replace(try NSRegularExpression(pattern: #"(?:hi|lo)?recindex=["']?0*(\d+)["']?"#, options: .caseInsensitive), in: s) { groups in
            guard let n = Int(groups[1]), let r = resources.byNumber[n] else { return "" }
            return "src=\"../\(r.path)\""
        }
        s = s.replacingOccurrences(of: #"<guide>.*?</guide>"#, with: "", options: [.regularExpression, .caseInsensitive])

        // Body only, then split at page breaks.
        var body = s
        if let open = body.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]) { body = String(body[open.upperBound...]) }
        if let close = body.range(of: "</body>", options: [.caseInsensitive, .backwards]) { body = String(body[..<close.lowerBound]) }
        let pieces = body.replacingOccurrences(of: #"<mbp:pagebreak[^>]*>"#, with: "\u{1}PAGEBREAK\u{1}", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: "\u{1}PAGEBREAK\u{1}")
        var chapters: [String] = []
        for piece in pieces {
            var cleaned = piece.replacingOccurrences(of: #"</?mbp:[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            let visible = cleaned.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmed
            if visible.isEmpty && !cleaned.lowercased().contains("<img") {
                // Keep anchors from empty pieces by moving them into the next chapter.
                if !chapters.isEmpty || !cleaned.isEmpty { chapters.append(cleaned) }
                continue
            }
            chapters.append(cleaned)
        }
        chapters = mergeEmpty(chapters)
        if chapters.isEmpty { chapters = [body] }

        // Which chapter holds each anchor.
        var anchorChapter: [String: Int] = [:]
        let idPattern = try NSRegularExpression(pattern: #"id="(filepos\d+)""#)
        for (i, c) in chapters.enumerated() {
            for m in idPattern.matches(in: c, range: NSRange(location: 0, length: (c as NSString).length)) {
                anchorChapter[(c as NSString).substring(with: m.range(at: 1))] = i
            }
        }
        func path(_ i: Int) -> String { String(format: "text/chapter%04d.xhtml", i) }
        let decode: (String) -> String = { latin in
            let bytes = latin.data(using: .isoLatin1) ?? Data()
            return MOBIHeader.decode(bytes, encoding: h.encoding)
        }
        for (i, c) in chapters.enumerated() {
            var chapter = replace(try NSRegularExpression(pattern: ##"href="#(filepos\d+)""##), in: c) { groups in
                let target = anchorChapter[groups[1]] ?? i
                return "href=\"\(target == i ? "" : (path(target) as NSString).lastPathComponent)#\(groups[1])\""
            }
            chapter = cleanLegacyMarkup(decode(chapter))
            let xhtml = normalizeXHTML("<html><head><title></title></head><body>\(chapter)</body></html>", title: builder.metadata.title, language: builder.metadata.language)
            builder.documents.append(.init(path: path(i), xhtml: xhtml, title: firstHeading(xhtml)))
        }

        if !ncx.isEmpty {
            builder.toc = buildTOC(ncx.map { e in
                let id = "filepos\(e.pos)"
                return (e.label, e.depth, anchorChapter[id].map { path($0) + "#" + id })
            })
        }
    }

    static func mergeEmpty(_ chapters: [String]) -> [String] {
        var result: [String] = []
        var carry = ""
        for c in chapters {
            let visible = c.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmed
            if visible.isEmpty && !c.lowercased().contains("<img") {
                carry += c
            } else {
                result.append(carry + c)
                carry = ""
            }
        }
        if !carry.isEmpty {
            if result.isEmpty { result.append(carry) } else { result[result.count - 1] += carry }
        }
        return result
    }

    /// MOBI 6 markup uses HTML 3 presentation (font, align, width on paragraphs). Map it to CSS.
    static func cleanLegacyMarkup(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"<font\b[^>]*>"#, with: "<span>", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</font>", with: "</span>", options: .caseInsensitive)
        s = s.replacingOccurrences(of: #"\salign=["']?(center|right|left|justify)["']?"#, with: " style=\"text-align:$1\"", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\svalign=["']?[a-z]+["']?"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(<(?:p|div|blockquote|h\d)\b[^>]*?)\s(?:height|width)=["']?[^"'\s>]*["']?"#, with: "$1", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(<(?:p|div|blockquote|h\d)\b[^>]*?)\s(?:height|width)=["']?[^"'\s>]*["']?"#, with: "$1", options: [.regularExpression, .caseInsensitive])
        return s
    }

    // MARK: Shared helpers

    /// Contents from flat (label, depth, href) entries.
    static func buildTOC(_ flat: [(String, Int, String?)]) -> [TOCEntry] {
        var roots: [TOCEntry] = []
        var stack: [(depth: Int, path: [Int])] = []
        func insert(_ entry: TOCEntry, at path: [Int]) {
            if path.isEmpty { roots.append(entry); return }
            func add(_ list: inout [TOCEntry], _ path: ArraySlice<Int>) {
                let i = path.first!
                if path.count == 1 { list[i].children.append(entry) } else { add(&list[i].children, path.dropFirst()) }
            }
            add(&roots, path[...])
        }
        for (label, depth, href) in flat {
            guard let href, !label.trimmed.isEmpty else { continue }
            while let last = stack.last, last.depth >= depth { stack.removeLast() }
            let parentPath = stack.last?.path ?? []
            insert(TOCEntry(title: label.collapsingWhitespace, href: href), at: parentPath)
            // Path of the new entry.
            var newPath = parentPath
            if parentPath.isEmpty { newPath = [roots.count - 1] } else {
                var list = roots
                for i in parentPath { list = list[i].children }
                newPath.append(list.count - 1)
            }
            stack.append((depth, newPath))
        }
        return roots
    }

    /// Parses markup (tidying it if needed) and returns a well-formed XHTML document.
    static func normalizeXHTML(_ markup: String, title: String, language: String) -> String {
        let data = Data(markup.utf8)
        let doc = (try? XMLDocument(data: data, options: [.nodePreserveWhitespace]))
            ?? (try? XMLDocument(data: data, options: [.documentTidyHTML, .nodePreserveWhitespace]))
        guard let root = doc?.rootElement() else {
            return EPUBBuilder.xhtml(title: title, body: "<p>\(markup.xmlEscaped)</p>", language: language.isEmpty ? "en" : language)
        }
        let head = root.descendants(named: "head").first
        let links = (head?.descendants(named: "link") ?? []).filter {
            ($0.attr("rel") ?? "").lowercased().contains("stylesheet") || ($0.attr("type") ?? "") == "text/css"
        }.compactMap { $0.attr("href") }
        let styles = (head?.descendants(named: "style") ?? []).map { "<style type=\"text/css\">\($0.stringValue?.xmlEscaped ?? "")</style>" }.joined()
        let body = root.descendants(named: "body").first
        let bodyMarkup = (body?.children ?? []).map { stripNamespace($0.xmlString(options: [.nodeCompactEmptyElement])) }.joined()
        var doc2 = EPUBBuilder.xhtml(title: title, body: bodyMarkup, stylesheets: links, language: language.isEmpty ? "en" : language)
        if !styles.isEmpty { doc2 = doc2.replacingOccurrences(of: "</head>", with: "\(styles)</head>") }
        if let bodyClass = body?.attr("class") {
            doc2 = doc2.replacingOccurrences(of: "<body>", with: "<body class=\"\(bodyClass.xmlEscaped)\">")
        }
        return doc2
    }

    static func stripNamespace(_ s: String) -> String {
        s.replacingOccurrences(of: #" xmlns="http://www.w3.org/1999/xhtml""#, with: "")
    }

    static func firstHeading(_ xhtml: String) -> String? {
        guard let r = xhtml.range(of: #"<h[1-3][^>]*>(.*?)</h[1-3]>"#, options: [.regularExpression]) else { return nil }
        let text = HTMLText.plain(String(xhtml[r]))
        return text.isEmpty ? nil : String(text.prefix(80))
    }

    /// Regex replacement with a closure that receives the capture groups (0 = whole match).
    static func replace(_ regex: NSRegularExpression, in s: String, _ transform: ([String]) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            out += transform(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
