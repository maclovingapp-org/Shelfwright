import Compression
import Foundation

/// Errors from reading or writing ZIP containers (EPUB, CBZ).
public enum ZipError: Error, Equatable, Sendable {
    case notAZip
    case truncated
    case unsupportedMethod(UInt16)
    case encryptedEntry(String)
    case zip64NotSupported
    case entryNotFound(String)
    case corruptEntry(String)
    case tooLarge(String)
}

/// One file inside a ZIP archive.
public struct ZipEntry: Sendable, Hashable {
    public let path: String
    public let method: UInt16
    public let crc32: UInt32
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let localHeaderOffset: Int
    public let isEncrypted: Bool
    public var isDirectory: Bool { path.hasSuffix("/") }
}

/// A read-only ZIP archive, written from the PKWARE APPNOTE description. Supports stored and deflated
/// entries, which is what EPUB and CBZ use. The file is memory-mapped, so opening is cheap.
public struct ZipArchive: Sendable {
    public let data: Data
    public let entries: [ZipEntry]
    private let index: [String: Int]
    /// Lowercased paths, for books whose manifest and archive differ in case or percent-encoding.
    private let looseIndex: [String: Int]

    /// Largest file unpacked from a book. Entries can claim, or hold, far more than the archive's own size.
    static let maxEntrySize = 1 << 30

    public init(url: URL) throws {
        // Mapped only where the file can't vanish while it's in use: a mapped file on a disk that is unplugged
        // ends the app.
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        self.data = data
        let entries = try Self.readCentralDirectory(data)
        self.entries = entries
        var index: [String: Int] = [:]
        for (i, entry) in entries.enumerated() where index[entry.path] == nil {
            index[entry.path] = i
        }
        self.index = index
        var loose: [String: Int] = [:]
        for (i, entry) in entries.enumerated() {
            for key in Set([entry.path.lowercased(), (entry.path.removingPercentEncoding ?? entry.path).lowercased()]) where loose[key] == nil { loose[key] = i }
        }
        looseIndex = loose
    }

    public func entry(_ path: String) -> ZipEntry? {
        if let i = index[path] { return entries[i] }
        return looseIndex[path.lowercased()].map { entries[$0] }
    }

    public func contains(_ path: String) -> Bool { entry(path) != nil }

    public func read(_ path: String) throws -> Data {
        guard let entry = entry(path) else { throw ZipError.entryNotFound(path) }
        return try read(entry)
    }

    public func read(_ entry: ZipEntry) throws -> Data {
        let compressed = try storedBytes(entry)
        switch entry.method {
        case 0:
            return compressed
        case 8:
            return try Deflate.inflate(compressed, expectedSize: entry.uncompressedSize, name: entry.path)
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }
    }

    /// The entry's bytes as they are in the archive, still compressed.
    func storedBytes(_ entry: ZipEntry) throws -> Data {
        if entry.isEncrypted { throw ZipError.encryptedEntry(entry.path) }
        let start = entry.localHeaderOffset
        guard data.count >= start + 30, data.u32le(start) == 0x0403_4B50 else { throw ZipError.corruptEntry(entry.path) }
        let nameLength = Int(data.u16le(start + 26))
        let extraLength = Int(data.u16le(start + 28))
        let begin = start + 30 + nameLength + extraLength
        let end = begin + entry.compressedSize
        guard end <= data.count else { throw ZipError.truncated }
        return data.subdata(in: (data.startIndex + begin)..<(data.startIndex + end))
    }

    public func readString(_ path: String) throws -> String {
        let data = try read(path)
        return String(decoding: data, as: UTF8.self)
    }

    private static func readCentralDirectory(_ data: Data) throws -> [ZipEntry] {
        guard data.count >= 22 else { throw ZipError.notAZip }
        // The end of central directory record is in the last 64 KiB + 22 bytes.
        let lowest = max(0, data.count - 65_557)
        var eocd = -1
        var i = data.count - 22
        while i >= lowest {
            if data.u32le(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(data.u16le(eocd + 10))
        let size = Int(data.u32le(eocd + 12))
        let offset = Int(data.u32le(eocd + 16))
        if count == 0xFFFF || offset == 0xFFFF_FFFF { throw ZipError.zip64NotSupported }
        guard offset + size <= data.count else { throw ZipError.truncated }
        var entries: [ZipEntry] = []
        entries.reserveCapacity(count)
        var p = offset
        for _ in 0..<count {
            guard p + 46 <= data.count, data.u32le(p) == 0x0201_4B50 else { throw ZipError.truncated }
            let flags = data.u16le(p + 8)
            let method = data.u16le(p + 10)
            let crc = data.u32le(p + 16)
            let compressed = Int(data.u32le(p + 20))
            let uncompressed = Int(data.u32le(p + 24))
            let nameLength = Int(data.u16le(p + 28))
            let extraLength = Int(data.u16le(p + 30))
            let commentLength = Int(data.u16le(p + 32))
            let local = Int(data.u32le(p + 42))
            guard p + 46 + nameLength <= data.count else { throw ZipError.truncated }
            let nameData = data.subdata(in: (data.startIndex + p + 46)..<(data.startIndex + p + 46 + nameLength))
            let name: String
            if flags & 0x0800 != 0 {
                name = String(decoding: nameData, as: UTF8.self)
            } else {
                name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            }
            entries.append(ZipEntry(
                path: name, method: method, crc32: crc, compressedSize: compressed,
                uncompressedSize: uncompressed, localHeaderOffset: local, isEncrypted: flags & 1 != 0
            ))
            p += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }
}

/// Raw DEFLATE (RFC 1951) through Apple's Compression framework, whose ZLIB algorithm is raw deflate.
public enum Deflate {
    public static func inflate(_ data: Data, expectedSize: Int, name: String = "") throws -> Data {
        if expectedSize == 0 { return Data() }
        // Stream decode so a wrong size in the header can't overflow a fixed buffer.
        var output = Data()
        // Deflate shrinks at most about 1,032 times; a larger claim is false.
        output.reserveCapacity(min(expectedSize, data.count * 1032 + 1024, ZipArchive.maxEntrySize))
        try stream(data, operation: COMPRESSION_STREAM_DECODE) {
            guard output.count + $0.count <= ZipArchive.maxEntrySize else { throw ZipError.tooLarge(name) }
            output.append($0)
        }
        if output.isEmpty { throw ZipError.corruptEntry(name) }
        return output
    }

    /// Inflates a zlib stream (2-byte header, raw deflate, Adler-32), as used in KF8 font records.
    public static func inflateZlib(_ data: Data) throws -> Data {
        guard data.count > 2 else { throw ZipError.truncated }
        var output = Data()
        try stream(data.dropFirst(2), operation: COMPRESSION_STREAM_DECODE) {
            guard output.count + $0.count <= ZipArchive.maxEntrySize else { throw ZipError.tooLarge("") }
            output.append($0)
        }
        return output
    }

    public static func deflate(_ data: Data) throws -> Data {
        var output = Data()
        try stream(data, operation: COMPRESSION_STREAM_ENCODE) { output.append($0) }
        return output
    }

    private static func stream(_ input: Data, operation: compression_stream_operation, sink: (Data) throws -> Void) throws {
        let bufferSize = 64 * 1024
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { destination.deallocate() }
        var stream = compression_stream(dst_ptr: destination, dst_size: 0, src_ptr: destination, src_size: 0, state: nil)
        guard compression_stream_init(&stream, operation, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.corruptEntry("stream")
        }
        defer { compression_stream_destroy(&stream) }
        var bytes = [UInt8](input)
        if bytes.isEmpty { bytes = [0] }
        let inputCount = input.count
        try bytes.withUnsafeBufferPointer { buffer in
            stream.src_ptr = buffer.baseAddress!
            stream.src_size = inputCount
            while true {
                stream.dst_ptr = destination
                stream.dst_size = bufferSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufferSize - stream.dst_size
                if produced > 0 { try sink(Data(bytes: destination, count: produced)) }
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.src_size == 0 { return }
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw ZipError.corruptEntry("deflate")
                }
            }
        }
    }
}

/// CRC-32 (IEEE 802.3), as ZIP needs it.
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in
            for byte in raw.bindMemory(to: UInt8.self) {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// Builds a ZIP archive in memory and writes it atomically. EPUB needs `mimetype` first and stored.
public struct ZipWriter {
    private struct Written {
        let path: Data
        let method: UInt16
        let crc: UInt32
        let compressed: Int
        let uncompressed: Int
        let offset: Int
    }

    private var output = Data()
    private var written: [Written] = []
    private var names = Set<String>()
    private let dosTime: UInt16
    private let dosDate: UInt16

    public init(date: Date = Date()) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        dosTime = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2))
        dosDate = UInt16((max(0, (c.year ?? 1980) - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
    }

    public var count: Int { written.count }

    public mutating func add(_ path: String, data: Data, compress: Bool = true) throws {
        guard !names.contains(path) else { return }
        names.insert(path)
        let crc = CRC32.checksum(data)
        var payload = data
        var method: UInt16 = 0
        if compress && data.count > 64 {
            let deflated = try Deflate.deflate(data)
            if deflated.count < data.count {
                payload = deflated
                method = 8
            }
        }
        append(path, payload: payload, method: method, crc: crc, uncompressed: data.count)
    }

    /// Copies an entry of another archive as it is, without unpacking it: nothing in it can change or get lost,
    /// even when it's damaged.
    mutating func add(_ entry: ZipEntry, from archive: ZipArchive) throws {
        guard !names.contains(entry.path) else { return }
        let payload = try archive.storedBytes(entry)
        names.insert(entry.path)
        append(entry.path, payload: payload, method: entry.method, crc: entry.crc32, uncompressed: entry.uncompressedSize)
    }

    private mutating func append(_ path: String, payload: Data, method: UInt16, crc: UInt32, uncompressed: Int) {
        let name = Data(path.utf8)
        let offset = output.count
        output.appendLE(UInt32(0x0403_4B50))
        output.appendLE(UInt16(20))
        output.appendLE(UInt16(0x0800))
        output.appendLE(method)
        output.appendLE(dosTime)
        output.appendLE(dosDate)
        output.appendLE(crc)
        output.appendLE(UInt32(payload.count))
        output.appendLE(UInt32(uncompressed))
        output.appendLE(UInt16(name.count))
        output.appendLE(UInt16(0))
        output.append(name)
        output.append(payload)
        written.append(Written(path: name, method: method, crc: crc, compressed: payload.count, uncompressed: uncompressed, offset: offset))
    }

    public mutating func add(_ path: String, string: String, compress: Bool = true) throws {
        try add(path, data: Data(string.utf8), compress: compress)
    }

    public func finish() -> Data {
        var result = output
        let start = result.count
        for entry in written {
            result.appendLE(UInt32(0x0201_4B50))
            result.appendLE(UInt16(0x031E))
            result.appendLE(UInt16(20))
            result.appendLE(UInt16(0x0800))
            result.appendLE(entry.method)
            result.appendLE(dosTime)
            result.appendLE(dosDate)
            result.appendLE(entry.crc)
            result.appendLE(UInt32(entry.compressed))
            result.appendLE(UInt32(entry.uncompressed))
            result.appendLE(UInt16(entry.path.count))
            result.appendLE(UInt16(0))
            result.appendLE(UInt16(0))
            result.appendLE(UInt16(0))
            result.appendLE(UInt16(0))
            result.appendLE(UInt32(0o100644 << 16))
            result.appendLE(UInt32(entry.offset))
            result.append(entry.path)
        }
        let size = result.count - start
        result.appendLE(UInt32(0x0605_4B50))
        result.appendLE(UInt16(0))
        result.appendLE(UInt16(0))
        result.appendLE(UInt16(written.count))
        result.appendLE(UInt16(written.count))
        result.appendLE(UInt32(size))
        result.appendLE(UInt32(start))
        result.appendLE(UInt16(0))
        return result
    }

    public func write(to url: URL) throws {
        try finish().write(to: url, options: .atomic)
    }
}
