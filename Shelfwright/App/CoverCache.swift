import AppKit
import ShelfwrightCore
import SwiftUI

/// Covers at display sizes. Thumbnails are made once per size from the stored cover, kept on disk
/// in the cache folder and in memory, and loaded off the main actor so scrolling stays smooth.
@MainActor
final class CoverCache {
    static let shared = CoverCache()
    private let memory = NSCache<NSString, NSImage>()
    private var locations: LibraryLocations?

    init() {
        memory.countLimit = 900
        // Large covers count for what they take: 900 of them would be several gigabytes.
        memory.totalCostLimit = 384 << 20
    }

    func configure(_ locations: LibraryLocations) {
        self.locations = locations
        memory.removeAllObjects()
    }

    /// Pixel sizes used by the interface (height in points × 2 for Retina, rounded up to a bucket).
    static func bucket(forPointHeight height: CGFloat) -> Int {
        let pixels = Int(height * 2)
        for b in [160, 280, 440, 700, 1100] where pixels <= b { return b }
        return 1400
    }

    func cached(_ book: Book, pixels: Int) -> NSImage? {
        memory.object(forKey: key(book, pixels))
    }

    func image(for book: Book, pixels: Int) async -> NSImage? {
        guard book.hasCover, let locations else { return nil }
        let k = key(book, pixels)
        if let hit = memory.object(forKey: k) { return hit }
        let source = locations.coverURL(book.uuid)
        let thumb = locations.thumbnails.appendingPathComponent("\(book.uuid)-\(pixels)-\(Int(book.modifiedAt.timeIntervalSince1970)).jpg")
        let image: NSImage? = await Task.detached(priority: .userInitiated) {
            if let data = try? Data(contentsOf: thumb), let image = NSImage(data: data) { return image }
            guard let cg = ImageCodec.thumbnail(url: source, maxPixel: pixels) else { return nil }
            if let jpeg = ImageCodec.jpeg(cg, quality: 0.86) { try? jpeg.write(to: thumb, options: .atomic) }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image {
            let size = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh * 4 } ?? pixels * pixels * 4
            memory.setObject(image, forKey: k, cost: size)
        }
        return image
    }

    func invalidate(_ book: Book) {
        for b in [160, 280, 440, 700, 1100, 1400] { memory.removeObject(forKey: key(book, b)) }
    }

    private func key(_ book: Book, _ pixels: Int) -> NSString {
        "\(book.uuid)-\(pixels)-\(Int(book.modifiedAt.timeIntervalSince1970))" as NSString
    }
}

/// A book's cover at a given height, with a typeset stand-in while it loads or when there is none.
struct CoverView: View {
    let book: Book
    let height: CGFloat
    @State private var image: NSImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let width = height * 0.66
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                CoverStandIn(book: book, height: height)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.cover))
        .overlay(RoundedRectangle(cornerRadius: Radius.cover).strokeBorder(Palette.ink.opacity(0.12), lineWidth: Stroke.hairline))
        .task(id: "\(book.uuid)-\(book.modifiedAt.timeIntervalSince1970)-\(Int(height))") {
            let pixels = CoverCache.bucket(forPointHeight: height)
            if let cached = CoverCache.shared.cached(book, pixels: pixels) { image = cached; return }
            image = await CoverCache.shared.image(for: book, pixels: pixels)
        }
        .accessibilityLabel("Cover of \(book.title)")
    }
}

/// A plain typeset cover for books without one: the spine colour, title and author.
struct CoverStandIn: View {
    let book: Book
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let background = SpineInk.spineColor(book.spineColor, dark: scheme == .dark)
        let ink = Color(nsColor: SpineInk.textColor(on: background))
        VStack(spacing: height * 0.04) {
            Spacer(minLength: 0)
            Text(book.title)
                .font(.garamond(max(9, height * 0.085), weight: 500))
                .multilineTextAlignment(.center)
                .lineLimit(4)
            Rectangle().fill(ink.opacity(0.6)).frame(width: height * 0.18, height: 1)
            Text(book.primaryAuthor)
                .font(.garamond(max(8, height * 0.06), italic: true))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        .padding(height * 0.07)
        .frame(width: height * 0.66, height: height)
        .background(Color(nsColor: background))
    }
}
