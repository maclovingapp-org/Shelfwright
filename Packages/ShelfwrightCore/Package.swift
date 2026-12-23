// swift-tools-version: 6.2
import PackageDescription

// Shelfwright's engine: formats (EPUB, MOBI, KF8, PDF, CBZ), conversion, the library database,
// import, search, lookups and devices. No interface code lives here.
let package = Package(
    name: "ShelfwrightCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ShelfwrightCore", targets: ["ShelfwrightCore"]),
        .library(name: "ShelfwrightRender", targets: ["ShelfwrightRender"]),
    ],
    targets: [
        .target(
            name: "ShelfwrightCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // EPUB to PDF uses the AppKit text system to lay out pages. Kept apart so the core stays UI-free.
        .target(name: "ShelfwrightRender", dependencies: ["ShelfwrightCore"]),
        .testTarget(
            name: "ShelfwrightCoreTests",
            dependencies: ["ShelfwrightCore", "ShelfwrightRender"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
