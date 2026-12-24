import Foundation

public enum MOBIError: Error, Equatable, Sendable, LocalizedError {
    case notAMOBI
    case truncated
    case protected
    case unsupportedCompression(UInt16)
    case corrupt(String)

    public var errorDescription: String? {
        switch self {
        case .notAMOBI: "The file isn't a MOBI or AZW3 book."
        case .truncated: "The file is cut short."
        case .protected: ProtectionKind.kindle.explanation
        case .unsupportedCompression(let c): "The book uses an unknown compression (\(c))."
        case .corrupt(let what): "The book is damaged (\(what))."
        }
    }
}

/// A Palm database: a header and a list of records. MOBI, AZW3 and PalmDOC files are Palm databases.
/// Layout from the Palm Database Format description on the MobileRead wiki.
public struct PalmDB: Sendable {
    public let data: Data
    public let name: String
    public let type: String
    public let creator: String
    public let recordOffsets: [Int]

    public init(data: Data) throws {
        guard data.count >= 78 else { throw MOBIError.notAMOBI }
        self.data = data
        name = String(decoding: data.slice(0, 32).prefix { $0 != 0 }, as: UTF8.self)
        type = data.ascii(60, 4)
        creator = data.ascii(64, 4)
        guard (type == "BOOK" && creator == "MOBI") || (type == "TEXt" && creator == "REAd") else { throw MOBIError.notAMOBI }
        let count = Int(data.u16be(76))
        guard data.count >= 78 + count * 8 else { throw MOBIError.truncated }
        recordOffsets = (0..<count).map { Int(data.u32be(78 + $0 * 8)) }
    }

    public var count: Int { recordOffsets.count }

    public func record(_ i: Int) -> Data {
        guard i >= 0, i < recordOffsets.count else { return Data() }
        let start = recordOffsets[i]
        let end = i + 1 < recordOffsets.count ? recordOffsets[i + 1] : data.count
        guard start <= end, end <= data.count else { return Data() }
        return data.slice(start, end - start)
    }
}

/// EXTH record types Shelfwright reads and writes.
public enum EXTH {
    public static let author = 100, publisher = 101, description = 103, isbn = 104, subject = 105,
                      published = 106, contributor = 108, rights = 109, asin = 113, kf8Boundary = 121,
                      resourceCount = 125, coverOffset = 201, thumbOffset = 202, hasFakeCover = 203,
                      creatorSoftware = 204, cdeType = 501, updatedTitle = 503, language = 524
}

/// One MOBI section (MOBI 6, or the KF8 half of a combined file, or a pure KF8 AZW3).
public struct MOBIHeader: Sendable {
    public let recordStart: Int          // index of this section's record 0 in the database
    public let compression: UInt16
    public let textLength: Int
    public let textRecordCount: Int
    public let encryption: UInt16
    public let mobiType: UInt32
    public let encoding: UInt32
    public let version: UInt32
    public let headerLength: Int
    public let firstNonBookIndex: Int
    public let fullName: String
    public let localeCode: UInt32
    public let firstImageIndex: Int
    public let huffmanRecord: Int
    public let huffmanCount: Int
    public let extraFlags: UInt16
    public let ncxIndex: Int
    public let fdstIndex: Int
    public let fragmentIndex: Int
    public let skeletonIndex: Int
    public let guideIndex: Int
    public let exth: [(type: Int, data: Data)]

    public var isKF8: Bool { version >= 8 }

    init(db: PalmDB, recordStart: Int) throws {
        let r0 = db.record(recordStart)
        guard r0.count >= 16 else { throw MOBIError.truncated }
        self.recordStart = recordStart
        compression = r0.u16be(0)
        textLength = Int(r0.u32be(4))
        textRecordCount = Int(r0.u16be(8))
        encryption = r0.u16be(12)
        let hasMOBI = r0.count >= 24 && r0.ascii(16, 4) == "MOBI"
        let headerLen = hasMOBI ? Int(r0.u32be(20)) : 0
        headerLength = headerLen
        let field: (Int) -> UInt32 = { offset in hasMOBI && 16 + headerLen > offset + 3 ? r0.u32be(offset) : 0xFFFF_FFFF }
        mobiType = hasMOBI ? r0.u32be(24) : 0
        encoding = hasMOBI ? r0.u32be(28) : 1252
        version = hasMOBI ? r0.u32be(36) : 1
        firstNonBookIndex = Int(field(80))
        let nameOffset = Int(field(84)), nameLength = Int(field(88))
        localeCode = field(92)
        firstImageIndex = Int(field(108))
        huffmanRecord = Int(field(112))
        huffmanCount = Int(field(116))
        let exthFlags = hasMOBI ? field(128) : 0
        extraFlags = hasMOBI && headerLen >= 0xE4 ? r0.u16be(0xF2) : 0
        ncxIndex = Int(field(0xF4))
        fdstIndex = Int(field(0xC0))
        fragmentIndex = Int(field(0xF8))
        skeletonIndex = Int(field(0xFC))
        guideIndex = Int(field(0x104))
        if hasMOBI, nameOffset != 0xFFFF_FFFF, nameOffset + nameLength <= r0.count {
            let nameData = r0.slice(nameOffset, nameLength)
            fullName = MOBIHeader.decode(nameData, encoding: encoding)
        } else {
            fullName = db.name
        }
        var records: [(Int, Data)] = []
        if hasMOBI, exthFlags != 0xFFFF_FFFF, exthFlags & 0x40 != 0 {
            let start = 16 + headerLen
            if r0.ascii(start, 4) == "EXTH" {
                let count = Int(r0.u32be(start + 8))
                var p = start + 12
                for _ in 0..<count {
                    let type = Int(r0.u32be(p)), length = Int(r0.u32be(p + 4))
                    guard length >= 8, p + length <= r0.count else { break }
                    records.append((type, r0.slice(p + 8, length - 8)))
                    p += length
                }
            }
        }
        exth = records
    }

    static func decode(_ data: Data, encoding: UInt32) -> String {
        if encoding == 65001 { return String(decoding: data, as: UTF8.self) }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    func strings(_ type: Int) -> [String] {
        exth.filter { $0.type == type }.map { MOBIHeader.decode($0.data, encoding: encoding).trimmed }.filter { !$0.isEmpty }
    }

    func number(_ type: Int) -> Int? {
        guard let d = exth.first(where: { $0.type == type })?.data, d.count >= 4 else { return nil }
        return Int(d.u32be(0))
    }
}

/// A MOBI or AZW3 (KF8) book, read from the formats as documented on the MobileRead wiki.
public struct MOBIFile: Sendable {
    public let db: PalmDB
    /// The MOBI 6 section, if any.
    public let mobi6: MOBIHeader?
    /// The KF8 section, if any (pure AZW3 or the second half of a combined file).
    public let kf8: MOBIHeader?

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        db = try PalmDB(data: data)
        let first = try MOBIHeader(db: db, recordStart: 0)
        if first.isKF8 {
            mobi6 = nil
            kf8 = first
        } else {
            mobi6 = first
            if let boundary = first.number(EXTH.kf8Boundary), boundary != 0xFFFF_FFFF, boundary < db.count,
               db.record(boundary - 1).prefix(8) == Data("BOUNDARY".utf8) || db.record(boundary).count > 0,
               let second = try? MOBIHeader(db: db, recordStart: boundary), second.isKF8 {
                kf8 = second
            } else {
                kf8 = nil
            }
        }
    }

    /// The section metadata comes from: KF8 when present.
    public var primary: MOBIHeader { kf8 ?? mobi6! }

    public var isProtected: Bool { (mobi6?.encryption ?? 0) != 0 || (kf8?.encryption ?? 0) != 0 }

    public var metadata: BookMetadata {
        let h = primary
        var m = BookMetadata()
        m.title = h.strings(EXTH.updatedTitle).first ?? h.fullName
        m.authors = h.strings(EXTH.author).flatMap { $0.contains("&") ? $0.components(separatedBy: "&") : [$0] }.map { AuthorName.display($0.trimmed) }
        m.publisher = h.strings(EXTH.publisher).first ?? ""
        m.summary = HTMLText.plain(h.strings(EXTH.description).first ?? "")
        m.tags = h.strings(EXTH.subject).flatMap { $0.components(separatedBy: ";") }.map(\.trimmed)
        m.published = OPFMetadata.normalizeDate(h.strings(EXTH.published).first ?? "")
        m.language = h.strings(EXTH.language).first ?? MOBIFile.language(h.localeCode)
        if let isbn = h.strings(EXTH.isbn).first.flatMap(ISBN.normalize) { m.identifiers["isbn"] = isbn }
        if let asin = h.strings(EXTH.asin).first { m.identifiers["asin"] = asin }
        if let source = h.strings(112).first, source.lowercased().hasPrefix("calibre:") == false, source.contains("gutenberg") {
            m.identifiers["gutenberg"] = source
        }
        return m.normalized()
    }

    /// Images and other resources start here.
    func firstResource(_ h: MOBIHeader) -> Int {
        if h.firstImageIndex != 0xFFFF_FFFF, h.firstImageIndex > 0 { return h.firstImageIndex + (h.isKF8 && h.firstImageIndex < h.recordStart ? h.recordStart : 0) }
        return h.recordStart + h.textRecordCount + 1
    }

    public func coverData() -> Data? {
        for h in [kf8, mobi6].compactMap({ $0 }) {
            let first = resourceBase(h)
            if let offset = h.number(EXTH.coverOffset), offset != 0xFFFF_FFFF {
                let rec = db.record(first + offset)
                if MediaType.imageExtension(for: rec) != nil { return rec }
            }
        }
        // Fall back to the first image.
        if let h = mobi6 ?? kf8 {
            var i = resourceBase(h)
            while i < db.count {
                let rec = db.record(i)
                if MediaType.imageExtension(for: rec) != nil { return rec }
                if rec.prefix(4) == Data("FLIS".utf8) || rec.prefix(4) == Data("EOF\0".utf8) { break }
                i += 1
            }
        }
        return nil
    }

    /// Record index of resource 0 (images are numbered from here).
    func resourceBase(_ h: MOBIHeader) -> Int {
        guard h.firstImageIndex != 0xFFFF_FFFF else { return h.recordStart + h.textRecordCount + 1 }
        // In combined files the KF8 header's image index is absolute; in pure KF8 it equals the absolute index too.
        return h.firstImageIndex
    }

    /// Decompressed text of a section.
    public func text(_ h: MOBIHeader) throws -> Data {
        if h.encryption != 0 { throw MOBIError.protected }
        var huff: HuffCDIC?
        if h.compression == 17480 {
            guard h.huffmanRecord != 0xFFFF_FFFF else { throw MOBIError.corrupt("missing HUFF") }
            let base = h.huffmanRecord + (h.isKF8 && h.huffmanRecord < h.recordStart ? h.recordStart : 0)
            huff = try HuffCDIC(huff: db.record(base), cdics: (1..<max(1, h.huffmanCount)).map { db.record(base + $0) })
        }
        var output = Data()
        output.reserveCapacity(min(h.textLength, db.data.count * 8))
        for i in 1...max(1, h.textRecordCount) {
            let raw = db.record(h.recordStart + i)
            let trimmed = raw.prefix(raw.count - MOBIFile.trailingSize(raw, flags: h.extraFlags))
            switch h.compression {
            case 1: output.append(trimmed)
            case 2: output.append(PalmDOC.decompress(Data(trimmed)))
            case 17480: output.append(try huff!.decompress(Data(trimmed)))
            default: throw MOBIError.unsupportedCompression(h.compression)
            }
        }
        if output.count > h.textLength && h.textLength > 0 { output = output.prefix(h.textLength) }
        return output
    }

    /// Size of the trailing entries at the end of a text record, per the extra-data flags.
    static func trailingSize(_ data: Data, flags: UInt16) -> Int {
        var size = 0
        var f = flags >> 1
        while f != 0 {
            if f & 1 != 0 {
                // A backward-encoded variable-width integer giving the entry's total size.
                var value = 0, shift = 0, pos = data.count - size
                while pos > 0 {
                    let byte = Int(data.byte(pos - 1))
                    value |= (byte & 0x7F) << shift
                    shift += 7
                    pos -= 1
                    if byte & 0x80 != 0 || shift >= 28 { break }
                }
                size += value
            }
            f >>= 1
        }
        if flags & 1 != 0, data.count > size {
            size += Int(data.byte(data.count - size - 1) & 0x3) + 1
        }
        return min(size, data.count)
    }

    static func language(_ locale: UInt32) -> String {
        let codes: [UInt32: String] = [9: "en", 7: "de", 12: "fr", 10: "es", 16: "it", 19: "nl", 22: "pt", 25: "ru",
                                       17: "ja", 4: "zh", 18: "ko", 29: "sv", 20: "nb", 6: "da", 11: "fi", 21: "pl"]
        return codes[locale & 0xFF] ?? ""
    }
}

/// PalmDOC LZ77 decompression.
enum PalmDOC {
    static func decompress(_ input: Data) -> Data {
        var out = [UInt8]()
        out.reserveCapacity(4096 + 64)
        let bytes = [UInt8](input)
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            i += 1
            switch c {
            case 0x01...0x08:
                let n = Int(c)
                let end = min(bytes.count, i + n)
                out.append(contentsOf: bytes[i..<end])
                i = end
            case 0x00, 0x09...0x7F:
                out.append(c)
            case 0x80...0xBF:
                guard i < bytes.count else { break }
                let pair = (Int(c) << 8 | Int(bytes[i])) & 0x3FFF
                i += 1
                let distance = pair >> 3
                let length = (pair & 7) + 3
                guard distance > 0, distance <= out.count else { continue }
                for _ in 0..<length { out.append(out[out.count - distance]) }
            default:
                out.append(0x20)
                out.append(c ^ 0x80)
            }
        }
        return Data(out)
    }

    /// PalmDOC compression: back references (3–10 bytes, up to 2047 back) found through a hash of the
    /// next three bytes, space-prefix pairs, and escaped runs for bytes that need them.
    static func compress(_ input: Data) -> Data {
        let bytes = [UInt8](input)
        let n = bytes.count
        var out = [UInt8]()
        out.reserveCapacity(n)
        var last = [Int](repeating: -1, count: 1 << 15)
        @inline(__always) func key(_ i: Int) -> Int {
            (Int(bytes[i]) << 10 ^ Int(bytes[i + 1]) << 5 ^ Int(bytes[i + 2])) & 0x7FFF
        }
        var i = 0
        while i < n {
            if i + 3 <= n {
                let k = key(i)
                let candidate = last[k]
                last[k] = i
                if candidate >= 0, i - candidate <= 2047, i - candidate > 0 {
                    var length = 0
                    while length < 10, i + length < n, bytes[candidate + length] == bytes[i + length] { length += 1 }
                    if length >= 3 {
                        let pair = 0x8000 | ((i - candidate) << 3) | (length - 3)
                        out.append(UInt8(pair >> 8))
                        out.append(UInt8(pair & 0xFF))
                        for j in (i + 1)..<min(n - 2, i + length) { last[key(j)] = j }
                        i += length
                        continue
                    }
                }
            }
            let c = bytes[i]
            if c == 0x20, i + 1 < n, (0x40...0x7F).contains(bytes[i + 1]) {
                out.append(bytes[i + 1] ^ 0x80)
                i += 2
                continue
            }
            if c == 0 || (0x09...0x7F).contains(c) {
                out.append(c)
                i += 1
                continue
            }
            var run = [UInt8]()
            while i < n, run.count < 8 {
                let b = bytes[i]
                if b == 0 || (0x09...0x7F).contains(b) { break }
                run.append(b)
                i += 1
            }
            out.append(UInt8(run.count))
            out.append(contentsOf: run)
        }
        return Data(out)
    }
}

/// HUFF/CDIC decompression (Mobipocket's Huffman dictionary compression).
struct HuffCDIC {
    private var dict1: [(codeLength: Int, terminal: Bool, maxCode: UInt64)] = []
    private var minCodes = [UInt64](repeating: 0, count: 33)
    private var maxCodes = [UInt64](repeating: 0, count: 33)
    private var dictionary: [(data: Data, done: Bool)] = []

    init(huff: Data, cdics: [Data]) throws {
        guard huff.ascii(0, 4) == "HUFF", huff.count >= 24 else { throw MOBIError.corrupt("HUFF") }
        let off1 = Int(huff.u32be(8)), off2 = Int(huff.u32be(12))
        for i in 0..<256 {
            let v = huff.u32be(off1 + i * 4)
            let codeLength = Int(v & 0x1F)
            let terminal = v & 0x80 != 0
            var maxCode = UInt64(v >> 8)
            if codeLength > 0 { maxCode = ((maxCode + 1) << UInt64(32 - codeLength)) - 1 }
            dict1.append((codeLength, terminal, maxCode))
        }
        for codeLength in 1...32 {
            let low = UInt64(huff.u32be(off2 + (codeLength - 1) * 8))
            let high = UInt64(huff.u32be(off2 + (codeLength - 1) * 8 + 4))
            minCodes[codeLength] = low << UInt64(32 - codeLength)
            maxCodes[codeLength] = ((high + 1) << UInt64(32 - codeLength)) - 1
        }
        for cdic in cdics {
            guard cdic.ascii(0, 4) == "CDIC" else { throw MOBIError.corrupt("CDIC") }
            let headerLength = Int(cdic.u32be(4))
            let phrases = Int(cdic.u32be(8))
            let bits = Int(cdic.u32be(12))
            // No more phrases than the record has room for, whatever its header says.
            let n = min(bits < 32 ? 1 << bits : 0, phrases - dictionary.count, (cdic.count - headerLength) / 2)
            for i in 0..<max(0, n) {
                let offset = Int(cdic.u16be(headerLength + i * 2))
                let blen = Int(cdic.u16be(headerLength + offset))
                let slice = cdic.slice(headerLength + offset + 2, blen & 0x7FFF)
                dictionary.append((slice, blen & 0x8000 != 0))
            }
        }
    }

    mutating func decompress(_ data: Data, depth: Int = 0) throws -> Data {
        guard depth < 32 else { throw MOBIError.corrupt("HUFF depth") }
        var output = Data()
        var bitsLeft = data.count * 8
        var padded = data
        padded.append(contentsOf: [UInt8](repeating: 0, count: 8))
        var pos = 0
        var x = padded.u64be(pos)
        var n = 32
        while true {
            if n <= 0 {
                pos += 4
                x = padded.u64be(pos)
                n += 32
            }
            let code = (x >> UInt64(n)) & 0xFFFF_FFFF
            var (codeLength, terminal, maxCode) = dict1[Int(code >> 24)]
            if !terminal {
                while codeLength < 32, code < minCodes[codeLength] { codeLength += 1 }
                maxCode = maxCodes[codeLength]
            }
            guard codeLength > 0 else { throw MOBIError.corrupt("HUFF code") }
            n -= codeLength
            bitsLeft -= codeLength
            if bitsLeft < 0 { break }
            guard maxCode >= code else { throw MOBIError.corrupt("HUFF code") }
            let r = Int((maxCode - code) >> UInt64(32 - codeLength))
            guard r < dictionary.count else { throw MOBIError.corrupt("CDIC index") }
            var entry = dictionary[r]
            if !entry.done {
                entry.data = try decompress(entry.data, depth: depth + 1)
                entry.done = true
                dictionary[r] = entry
            }
            output.append(entry.data)
            // A text record holds 4 KB; phrases made of phrases can multiply without end.
            guard output.count <= 1 << 20 else { throw MOBIError.corrupt("HUFF size") }
        }
        return output
    }
}
