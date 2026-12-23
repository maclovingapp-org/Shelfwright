import Foundation

// Little- and big-endian reads for the binary formats (ZIP is little-endian, Palm/MOBI big-endian).
// Offsets are relative to the Data's start, and reads past the end return 0 so callers check sizes once.
extension Data {
    @inline(__always) func byte(_ offset: Int) -> UInt8 {
        guard offset >= 0, offset < count else { return 0 }
        return self[startIndex + offset]
    }

    func u16le(_ o: Int) -> UInt16 { UInt16(byte(o)) | UInt16(byte(o + 1)) << 8 }
    func u32le(_ o: Int) -> UInt32 {
        UInt32(byte(o)) | UInt32(byte(o + 1)) << 8 | UInt32(byte(o + 2)) << 16 | UInt32(byte(o + 3)) << 24
    }
    func u16be(_ o: Int) -> UInt16 { UInt16(byte(o)) << 8 | UInt16(byte(o + 1)) }
    func u32be(_ o: Int) -> UInt32 {
        UInt32(byte(o)) << 24 | UInt32(byte(o + 1)) << 16 | UInt32(byte(o + 2)) << 8 | UInt32(byte(o + 3))
    }
    func u64be(_ o: Int) -> UInt64 { UInt64(u32be(o)) << 32 | UInt64(u32be(o + 4)) }

    func slice(_ offset: Int, _ length: Int) -> Data {
        let lower = Swift.max(0, Swift.min(count, offset))
        let upper = Swift.max(lower, Swift.min(count, offset + length))
        return subdata(in: (startIndex + lower)..<(startIndex + upper))
    }

    func ascii(_ offset: Int, _ length: Int) -> String {
        String(decoding: slice(offset, length), as: UTF8.self)
    }

    mutating func appendLE(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func appendLE(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { append(UInt8((v >> UInt32(s)) & 0xFF)) } }
    mutating func appendBE(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(v & 0xFF)) }
    mutating func appendBE(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { append(UInt8((v >> UInt32(s)) & 0xFF)) } }

    func range(of needle: Data, from: Int) -> Int? {
        guard !needle.isEmpty, from < count else { return nil }
        return range(of: needle, in: (startIndex + Swift.max(0, from))..<endIndex).map { $0.lowerBound - startIndex }
    }
}
