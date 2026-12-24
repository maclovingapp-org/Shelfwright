import Foundation

/// A MOBI/KF8 index (INDX records with a TAGX table and CNCX string records), as described in the
/// MobileRead wiki's MOBI and KF8 pages. Used for the NCX (contents), skeleton and fragment tables.
struct MOBIIndex {
    struct Entry {
        let name: String
        let tags: [Int: [Int]]
    }

    let entries: [Entry]
    let cncx: [Int: String]

    init(db: PalmDB, start: Int, encoding: UInt32 = 65001) throws {
        let header = db.record(start)
        guard header.ascii(0, 4) == "INDX" else { throw MOBIError.corrupt("INDX") }
        let headerLength = Int(header.u32be(4))
        let recordCount = min(Int(header.u32be(24)), db.count)   // counts come from the file; its size is the limit
        let cncxCount = min(Int(header.u32be(52)), db.count)

        // TAGX: control byte count and the tag table (tag, values per entry, mask, end flag).
        var tagTable: [(tag: Int, count: Int, mask: Int, end: Int)] = []
        var controlByteCount = 1
        if header.ascii(headerLength, 4) == "TAGX" {
            let length = Int(header.u32be(headerLength + 4))
            controlByteCount = min(Int(header.u32be(headerLength + 8)), 255)
            var p = headerLength + 12
            while p + 4 <= min(header.count, headerLength + length) {
                tagTable.append((Int(header.byte(p)), Int(header.byte(p + 1)), Int(header.byte(p + 2)), Int(header.byte(p + 3))))
                p += 4
            }
        }

        var cncx: [Int: String] = [:]
        for c in 0..<cncxCount {
            let rec = db.record(start + recordCount + 1 + c)
            var p = 0
            while p < rec.count {
                let (consumed, length) = MOBIIndex.forwardVarint(rec, p)
                guard consumed > 0, length >= 0, p + consumed + length <= rec.count else { break }
                let text = rec.slice(p + consumed, length)
                cncx[c * 0x10000 + p] = MOBIHeader.decode(text, encoding: encoding)
                p += consumed + length
            }
        }
        self.cncx = cncx

        var entries: [Entry] = []
        for r in 1...max(1, recordCount) where recordCount > 0 {
            let rec = db.record(start + r)
            guard rec.ascii(0, 4) == "INDX" else { continue }
            let idxt = Int(rec.u32be(20))
            let count = min(Int(rec.u32be(24)), rec.count / 2)
            guard rec.ascii(idxt, 4) == "IDXT" else { continue }
            var offsets = (0..<count).map { Int(rec.u16be(idxt + 4 + $0 * 2)) }
            offsets.append(idxt)
            for e in 0..<count {
                let begin = offsets[e], end = offsets[e + 1]
                guard begin < end, end <= rec.count else { continue }
                let nameLength = Int(rec.byte(begin))
                let name = MOBIHeader.decode(rec.slice(begin + 1, nameLength), encoding: encoding)
                var p = begin + 1 + nameLength
                let controls = (0..<controlByteCount).map { Int(rec.byte(p + $0)) }
                p += controlByteCount
                var pending: [(tag: Int, perEntry: Int, valueCount: Int?, byteCount: Int?)] = []
                var controlIndex = 0
                for t in tagTable {
                    if t.end == 1 { controlIndex += 1; continue }
                    guard controlIndex < controls.count else { break }
                    var value = controls[controlIndex] & t.mask
                    guard value != 0 else { continue }
                    if value == t.mask {
                        if t.mask.nonzeroBitCount > 1 {
                            let (consumed, bytes) = MOBIIndex.forwardVarint(rec, p)
                            p += consumed
                            pending.append((t.tag, t.count, nil, bytes))
                        } else {
                            pending.append((t.tag, t.count, 1, nil))
                        }
                    } else {
                        var mask = t.mask
                        while mask & 1 == 0 { mask >>= 1; value >>= 1 }
                        pending.append((t.tag, t.count, value, nil))
                    }
                }
                var tags: [Int: [Int]] = [:]
                for item in pending {
                    var values: [Int] = []
                    if let valueCount = item.valueCount {
                        for _ in 0..<(valueCount * item.perEntry) {
                            let (consumed, v) = MOBIIndex.forwardVarint(rec, p)
                            p += consumed
                            values.append(v)
                        }
                    } else if let byteCount = item.byteCount {
                        var total = 0
                        while total < byteCount {
                            let (consumed, v) = MOBIIndex.forwardVarint(rec, p)
                            guard consumed > 0 else { break }
                            p += consumed
                            total += consumed
                            values.append(v)
                        }
                    }
                    tags[item.tag] = values
                }
                entries.append(Entry(name: name, tags: tags))
            }
        }
        self.entries = entries
    }

    /// Forward variable-width integer: 7 bits per byte, the last byte has the high bit set.
    static func forwardVarint(_ data: Data, _ offset: Int) -> (consumed: Int, value: Int) {
        var value = 0
        var p = offset
        while p < data.count {
            let b = Int(data.byte(p))
            value = (value << 7) | (b & 0x7F)
            p += 1
            if b & 0x80 != 0 { break }
            if p - offset > 5 { break }
        }
        return (p - offset, value)
    }
}

/// Base-32 numbers (0-9, A-V) used in KF8 links.
enum Base32 {
    static func decode(_ s: Substring) -> Int? {
        var value = 0
        for c in s.uppercased() {
            guard let d = c.wholeNumberValue ?? (c.isLetter ? Int(c.asciiValue ?? 0) - 55 : nil), d < 32 else { return nil }
            value = value * 32 + d
        }
        return value
    }
}
