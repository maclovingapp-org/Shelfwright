import Foundation

/// Small helpers over Foundation's XMLDocument, which is namespace-aware enough for OPF, NCX and XHTML
/// when elements are matched by local name.
public enum XML {
    /// For every parse: a book's XML may not pull in other files on this Mac (external entities).
    public static let safe: XMLNode.Options = [.nodeLoadExternalEntitiesNever]

    static func document(_ data: Data, tidy: Bool = false) throws -> XMLDocument {
        do {
            return try XMLDocument(data: data, options: [.nodePreserveWhitespace, .nodePreserveCDATA, safe])
        } catch {
            guard tidy else { throw error }
            return try XMLDocument(data: data, options: [.documentTidyXML, .nodePreserveWhitespace, safe])
        }
    }

    /// Parses HTML that may not be well-formed XML into an XHTML document.
    static func htmlDocument(_ data: Data) throws -> XMLDocument {
        if let doc = try? XMLDocument(data: data, options: [.nodePreserveWhitespace, safe]) { return doc }
        return try XMLDocument(data: data, options: [.documentTidyHTML, .nodePreserveWhitespace, safe])
    }
}

extension XMLNode {
    var localNameOrName: String {
        (self as? XMLElement)?.localName ?? localName ?? name ?? ""
    }
}

extension XMLElement {
    /// Direct children with this local name (any namespace).
    func children(named local: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { ($0.localName ?? $0.name) == local }
    }

    func child(named local: String) -> XMLElement? { children(named: local).first }

    /// All descendants with this local name, in document order.
    func descendants(named local: String) -> [XMLElement] {
        var result: [XMLElement] = []
        func walk(_ node: XMLNode) {
            for child in node.children ?? [] {
                guard let element = child as? XMLElement else { continue }
                if (element.localName ?? element.name) == local { result.append(element) }
                walk(element)
            }
        }
        walk(self)
        return result
    }

    /// An attribute by local name, ignoring its prefix ("opf:role" matches "role").
    func attr(_ local: String) -> String? {
        if let a = attribute(forName: local)?.stringValue { return a }
        for a in attributes ?? [] where (a.localName ?? a.name) == local || a.name?.hasSuffix(":" + local) == true {
            return a.stringValue
        }
        return nil
    }

    var text: String { (stringValue ?? "").collapsingWhitespace }

    /// Every descendant element, in document order.
    var allDescendants: [XMLElement] {
        var result: [XMLElement] = []
        func walk(_ node: XMLNode) {
            for child in node.children ?? [] {
                guard let element = child as? XMLElement else { continue }
                result.append(element)
                walk(element)
            }
        }
        walk(self)
        return result
    }
}

/// Resolves hrefs inside a book against the directory of the file that contains them.
enum BookPath {
    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Joins `href` (percent-encoded, maybe with ../) to `base` directory; returns path and fragment.
    static func resolve(_ href: String, relativeTo base: String) -> (path: String, fragment: String?) {
        var href = href
        var fragment: String?
        if let hash = href.firstIndex(of: "#") {
            fragment = String(href[href.index(after: hash)...])
            href = String(href[..<hash])
        }
        if let q = href.firstIndex(of: "?") { href = String(href[..<q]) }
        let decoded = href.removingPercentEncoding ?? href
        if decoded.isEmpty { return ("", fragment) }
        var parts = decoded.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for component in decoded.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(component))
            }
        }
        return (parts.joined(separator: "/"), fragment)
    }

    /// A relative href from the directory `fromDir` to `path`, percent-encoded for XML attributes.
    static func relative(_ path: String, fromDirectory fromDir: String) -> String {
        let from = fromDir.split(separator: "/").map(String.init)
        let to = path.split(separator: "/").map(String.init)
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let ups = Array(repeating: "..", count: from.count - common)
        let rest = to[common...]
        let joined = (ups + rest).joined(separator: "/")
        return joined.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?"))) ?? joined
    }
}

public enum MediaType {
    public static func guess(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "xhtml", "xht", "html", "htm": "application/xhtml+xml"
        case "css": "text/css"
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "svg": "image/svg+xml"
        case "webp": "image/webp"
        case "ncx": "application/x-dtbncx+xml"
        case "otf": "font/otf"
        case "ttf": "font/ttf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "js": "application/javascript"
        case "mp3": "audio/mpeg"
        case "mp4", "m4a": "audio/mp4"
        case "smil": "application/smil+xml"
        case "opf": "application/oebps-package+xml"
        case "xml": "application/xml"
        case "txt": "text/plain"
        default: "application/octet-stream"
        }
    }

    public static func imageExtension(for data: Data) -> String? {
        if data.count >= 3, data.byte(0) == 0xFF, data.byte(1) == 0xD8 { return "jpg" }
        if data.count >= 8, data.byte(0) == 0x89, data.byte(1) == 0x50, data.byte(2) == 0x4E, data.byte(3) == 0x47 { return "png" }
        if data.count >= 4, data.ascii(0, 4) == "GIF8" { return "gif" }
        if data.count >= 2, data.byte(0) == 0x42, data.byte(1) == 0x4D { return "bmp" }
        if data.count >= 12, data.ascii(0, 4) == "RIFF", data.ascii(8, 4) == "WEBP" { return "webp" }
        return nil
    }
}
