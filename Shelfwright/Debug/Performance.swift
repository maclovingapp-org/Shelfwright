#if DEBUG
import AppKit
import ShelfwrightCore
import SwiftUI

/// Debug-only performance run (-ShelfwrightPerf <name>): a separate 10,000-book library, then
/// timings for search, shelf layout and scrolling the real shelf view. Results go to tmp/<name>/perf.md.
@MainActor
enum Performance {
    static func run(model: AppModel, output: URL, count: Int = 10_000) async {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var lines: [String] = []
        guard let store = model.store else { return }
        if model.books.count < count {
            let start = Date()
            let source = FileManager.default.temporaryDirectory.appendingPathComponent("perf-source.epub")
            if !FileManager.default.fileExists(atPath: source.path) {
                try? FixtureFactory.epub(FixtureFactory.Spec(title: "Source", author: "Perf")).write(to: source)
            }
            let specs = FixtureFactory.specs(count: count - model.books.count, seed: 77)
            await Task.detached {
                for (i, spec) in specs.enumerated() {
                    var m = BookMetadata(title: spec.title, authors: [spec.author], series: spec.series, seriesIndex: spec.seriesIndex,
                                         publisher: spec.publisher, published: String(spec.year), language: spec.language, summary: spec.summary, tags: spec.tags)
                    m.identifiers["isbn"] = spec.isbn
                    let cover = FixtureFactory.cover(spec, width: 120, height: 180)
                    _ = try? await store.add(InspectedBook(format: .epub, metadata: m, cover: cover, protection: nil), from: source, mode: .inPlace,
                                             hash: "perf-\(i)-\(UUID().uuidString)", size: 300_000)
                }
            }.value
            lines.append("- Built a \(count.formatted())-book library in \(String(format: "%.0f", Date().timeIntervalSince(start))) s")
            await model.reload()
        }
        model.place = .all
        model.viewMode = .shelf
        model.shelfStyle = .spines
        model.searchText = ""
        model.refresh()
        lines.append("- Books: \(model.books.count.formatted())")

        // Search.
        var worst = 0.0
        for q in ["lantern", "author:vance", "tag:mystery year:<1900", "-fiction harbour", "orchard ashdown"] {
            let t0 = Date()
            _ = model.searchIndex.search(SearchQuery(q))
            worst = max(worst, Date().timeIntervalSince(t0))
        }
        lines.append("- Search, slowest of 5 queries: \(String(format: "%.1f", worst * 1000)) ms (target under 100 ms)")
        let tRefresh = Date()
        model.refresh()
        lines.append("- Filter, sort and group all books: \(String(format: "%.1f", Date().timeIntervalSince(tRefresh) * 1000)) ms")
        let tLayout = Date()
        let rows = ShelfLayout.rows(model.groups, width: 900, style: .spines)
        lines.append("- Shelf layout for \(rows.count.formatted()) shelves: \(String(format: "%.1f", Date().timeIntervalSince(tLayout) * 1000)) ms")

        // Scroll the real shelf: move the scroll view and force a full layout and draw each step.
        try? await Task.sleep(for: .seconds(3))
        guard let window = Snapshots.libraryWindow, let scroll = findScrollView(window.contentView) else {
            lines.append("- Scrolling: shelf scroll view not found")
            write(lines, output)
            return
        }
        let document = scroll.documentView?.frame.height ?? 0
        let step: CGFloat = 120
        var frames: [Double] = []
        var y: CGFloat = 0
        let steps = 600
        for _ in 0..<steps {
            y += step
            let t0 = CACurrentMediaTime()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            CATransaction.flush()
            frames.append(CACurrentMediaTime() - t0)
            await Task.yield()
        }
        frames.sort()
        let median = frames[frames.count / 2] * 1000, p95 = frames[Int(Double(frames.count) * 0.95)] * 1000, maxF = (frames.last ?? 0) * 1000
        lines.append("- Scrolling \(steps) steps of \(Int(step)) pt through \(Int(document).formatted()) pt of shelves: median \(String(format: "%.1f", median)) ms, 95th percentile \(String(format: "%.1f", p95)) ms, worst \(String(format: "%.1f", maxF)) ms per step (16.7 ms is one frame at 60 Hz)")
        let rss = residentMemory()
        lines.append("- Memory after scrolling: \(rss / 1_048_576) MB resident")
        write(lines, output)
    }

    static func write(_ lines: [String], _ output: URL) {
        let text = "# Shelfwright performance (Debug build)\n\n" + lines.joined(separator: "\n") + "\n"
        try? text.write(to: output.appendingPathComponent("perf.md"), atomically: true, encoding: .utf8)
        try? Data().write(to: output.appendingPathComponent("done"))
    }

    static func findScrollView(_ view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let s = view as? NSScrollView, (s.documentView?.frame.height ?? 0) > 20_000 { return s }
        for sub in view.subviews { if let found = findScrollView(sub) { return found } }
        return nil
    }

    static func residentMemory() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}
#endif
