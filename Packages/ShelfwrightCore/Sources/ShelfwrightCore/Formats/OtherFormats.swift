import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A comic book archive (ZIP of images, optionally with ComicInfo.xml).
public struct ComicArchive: Sendable {
    public let archive: ZipArchive
    /// Image entries in reading order (natural sort, so "page10" follows "page9").
    public let pages: [ZipEntry]

    public init(url: URL) throws { try self.init(archive: ZipArchive(url: url)) }

    public init(archive: ZipArchive) throws {
        self.archive = archive
        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "avif"]
        pages = archive.entries.filter { e in
            !e.isDirectory && !e.path.hasPrefix("__MACOSX") && !(e.path as NSString).lastPathComponent.hasPrefix(".")
                && imageExtensions.contains((e.path as NSString).pathExtension.lowercased())
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if archive.entries.contains(where: \.isEncrypted) { throw ZipError.encryptedEntry("comic") }
    }

    public func page(_ i: Int) throws -> Data { try archive.read(pages[i]) }

    public var metadata: BookMetadata {
        var m = BookMetadata()
        if let entry = archive.entries.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }),
           let data = try? archive.read(entry), let doc = try? XML.document(data, tidy: true), let root = doc.rootElement() {
            func v(_ name: String) -> String { root.child(named: name)?.text ?? "" }
            m.title = v("Title")
            m.series = v("Series")
            m.seriesIndex = Double(v("Number"))
            m.authors = v("Writer").split(separator: ",").map { String($0).trimmed }
            m.publisher = v("Publisher")
            m.summary = v("Summary")
            m.tags = v("Genre").split(separator: ",").map { String($0).trimmed } + v("Tags").split(separator: ",").map { String($0).trimmed }
            m.language = v("LanguageISO")
            if let year = Int(v("Year")) {
                let month = Int(v("Month")) ?? 0
                m.published = month > 0 ? String(format: "%04d-%02d", year, month) : String(year)
            }
            if !m.series.isEmpty, m.title.isEmpty {
                m.title = m.series + (m.seriesIndex.map { " " + EPUBWriter.formatIndex($0) } ?? "")
            }
            if let rating = Double(v("CommunityRating")), rating.isFinite { m.rating = Int(min(5, max(0, rating)).rounded()) }
        }
        m.pageCount = pages.count
        return m.normalized()
    }

    public func coverData() -> Data? {
        guard !pages.isEmpty else { return nil }
        return try? archive.read(pages[0])
    }
}

/// PDF details and cover through Core Graphics (no PDFKit, no AppKit).
public struct PDFInfo: Sendable {
    public let metadata: BookMetadata
    public let pageCount: Int
    public let isLocked: Bool

    public init(url: URL) throws {
        guard let doc = CGPDFDocument(url as CFURL) else { throw PDFInfoError.unreadable }
        isLocked = doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("")
        pageCount = doc.numberOfPages
        var m = BookMetadata()
        if !isLocked, let info = doc.info {
            func string(_ key: String) -> String {
                var value: CGPDFStringRef?
                guard CGPDFDictionaryGetString(info, key, &value), let value,
                      let s = CGPDFStringCopyTextString(value) as String? else { return "" }
                return s.trimmed
            }
            m.title = string("Title")
            let author = string("Author")
            m.authors = author.isEmpty ? [] : author.components(separatedBy: CharacterSet(charactersIn: ";&")).flatMap {
                $0.contains(" and ") ? $0.components(separatedBy: " and ") : [$0]
            }.map(\.trimmed).filter { !$0.isEmpty }
            m.summary = string("Subject")
            let keywords = string("Keywords")
            m.tags = keywords.isEmpty ? [] : keywords.components(separatedBy: CharacterSet(charactersIn: ",;")).map(\.trimmed)
            var date: CGPDFStringRef?
            if CGPDFDictionaryGetString(info, "CreationDate", &date), let date, let d = CGPDFStringCopyDate(date) as Date? {
                m.published = String(Calendar(identifier: .gregorian).component(.year, from: d))
            }
        }
        m.pageCount = pageCount
        metadata = m.normalized()
    }

    /// Renders the first page as a JPEG cover (about `height` pixels tall).
    public static func cover(url: URL, height: CGFloat = 900) -> Data? {
        guard let doc = CGPDFDocument(url as CFURL), !(doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("")),
              let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        // Shapes no cover has (a page size can be any number) would ask for a picture of any width.
        guard box.height > 0, box.width > 0, box.width.isFinite, box.height.isFinite, box.width / box.height < 20 else { return nil }
        let scale = height / box.height
        let width = max(1, Int(box.width * scale)), h = Int(height)
        guard let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { return nil }
        return ImageCodec.jpeg(image, quality: 0.85)
    }
}

public enum PDFInfoError: Error, LocalizedError {
    case unreadable
    public var errorDescription: String? { "The PDF can't be read." }
}

/// JPEG encoding and downscaling through ImageIO.
public enum ImageCodec {
    public static func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Decodes and downsizes in one step (fast, low memory).
    public static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    public static func thumbnail(url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A JPEG no larger than `maxPixel` on its long side.
    public static func normalizedJPEG(_ data: Data, maxPixel: Int = 1400, quality: Double = 0.85) -> Data? {
        guard let image = thumbnail(data, maxPixel: maxPixel) else { return nil }
        return jpeg(image, quality: quality)
    }

    /// The cover's characteristic colour for its spine: the most saturated common colour, as sRGB 0–1.
    public static func spineColor(_ image: CGImage) -> (r: Double, g: Double, b: Double) {
        let size = 12
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (0.4, 0.4, 0.4)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        // Weighted average, favouring saturated mid-tone pixels so the spine reads like the cover.
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255, pg = Double(pixels[i + 1]) / 255, pb = Double(pixels[i + 2]) / 255
            let maxC = max(pr, pg, pb), minC = min(pr, pg, pb)
            let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
            let midness = 1 - abs((maxC + minC) / 2 - 0.5) * 1.4
            let weight = 0.15 + saturation * saturation * 2 + max(0, midness) * 0.3
            r += pr * weight; g += pg * weight; b += pb * weight; total += weight
        }
        guard total > 0 else { return (0.4, 0.4, 0.4) }
        return (r / total, g / total, b / total)
    }
}
