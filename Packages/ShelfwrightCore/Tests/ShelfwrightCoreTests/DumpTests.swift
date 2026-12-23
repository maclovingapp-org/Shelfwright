import Foundation
import Testing
@testable import ShelfwrightCore

/// Writes converted fixtures to $SW_DUMP for manual inspection (and opening in Apple Books).
@Test(.enabled(if: ProcessInfo.processInfo.environment["SW_DUMP"] != nil))
func dumpConversions() throws {
    let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SW_DUMP"]!)
    for name in ["alice.mobi", "yellow-wallpaper.mobi", "alice.azw3", "modest-proposal.azw3"] {
        let data = try MOBIConverter.epub(from: MOBIFile(url: Fixture.url(name)))
        try data.write(to: out.appendingPathComponent(name + ".epub"))
    }
}
