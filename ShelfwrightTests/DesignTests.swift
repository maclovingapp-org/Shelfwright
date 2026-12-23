import AppKit
import Testing
@testable import Shelfwright
import ShelfwrightCore

/// Checks the design tokens and the shelf layout inside the app target.
@MainActor
struct DesignTests {
    @Test func spineTextAlwaysReadable() {
        // Every possible cover colour gives spine text of at least 4.5:1 in both appearances.
        var worst: CGFloat = 99
        for r in stride(from: 0, through: 255, by: 17) {
            for g in stride(from: 0, through: 255, by: 17) {
                for b in stride(from: 0, through: 255, by: 17) {
                    for dark in [false, true] {
                        let bg = SpineInk.spineColor(r << 16 | g << 8 | b, dark: dark)
                        worst = min(worst, SpineInk.contrast(SpineInk.textColor(on: bg), bg))
                    }
                }
            }
        }
        #expect(worst >= 4.5, "worst spine contrast \(worst)")
    }

    @Test func bundledFontsLoad() {
        BundledFonts.register()
        for face in [TypeFace.garamond(), .garamond(weight: 600), .garamond(italic: true), .jost(), .jost(weight: 500), .jost(weight: 600)] {
            #expect(NSFont(name: face.postScriptName(), size: 12) != nil, "\(face.postScriptName())")
        }
    }

    @Test func glyphsDrawInsideTheirGrid() {
        for glyph in Glyph.allCases {
            let path = GlyphShape(glyph: glyph).path(in: CGRect(x: 0, y: 0, width: 16, height: 16))
            let box = path.boundingRect
            #expect(!path.isEmpty, "\(glyph)")
            #expect(box.minX >= 0 && box.minY >= 0 && box.maxX <= 16.01 && box.maxY <= 16.01, "\(glyph) \(box)")
        }
    }

    @Test func shelfLayoutPacksTenThousandBooksQuickly() {
        let specs = FixtureFactory.specs(count: 10_000, seed: 5)
        let books = specs.enumerated().map { i, s in
            Book(id: BookID(i), uuid: "\(i)", metadata: BookMetadata(title: s.title, authors: [s.author]), files: [],
                 hasCover: true, spineColor: 0x884422, addedAt: .now, modifiedAt: .now)
        }
        let groups = Dictionary(grouping: books) { $0.metadata.authors[0] }.map { ShelfGroup(id: $0.key, label: $0.key, place: nil, books: $0.value) }
        let start = Date()
        let rows = ShelfLayout.rows(groups, width: 900, style: .spines)
        #expect(Date().timeIntervalSince(start) < 0.1)
        #expect(rows.reduce(0) { $0 + $1.items.count } == 10_000)
        for row in rows {
            let width = row.segments.reduce(0) { $0 + $1.width } + CGFloat(max(0, row.segments.count - 1)) * ShelfLayout.groupGap
            #expect(width <= 900 || row.items.count == 1)
        }
        // Every group starts exactly once.
        #expect(rows.flatMap(\.segments).filter { !$0.continued }.count == groups.count)
    }
}
