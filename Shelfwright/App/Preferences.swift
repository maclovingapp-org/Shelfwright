import Foundation
import ShelfwrightCore
import SwiftUI

/// Where the person is in the library.
enum Place: Hashable, Codable {
    case all, reading, recent, authors, series, tags
    case author(String), seriesNamed(String), tag(String)
    case collection(Int64), saved(Int64)
    case duplicates, missingCovers, missingDetails, protected
    case device(String)

    var title: String {
        switch self {
        case .all: "All Books"
        case .reading: "Reading Now"
        case .recent: "Recently Added"
        case .authors: "Authors"
        case .series: "Series"
        case .tags: "Tags"
        case .author(let name): AuthorName.display(name)
        case .seriesNamed(let name): name
        case .tag(let name): name
        case .collection, .saved, .device: ""
        case .duplicates: "Possible Duplicates"
        case .missingCovers: "Missing Covers"
        case .missingDetails: "Missing Details"
        case .protected: "Protected Books"
        }
    }

    /// Index pages (authors, series, tags) list names rather than books.
    var isIndex: Bool { self == .authors || self == .series || self == .tags }
}

enum ViewMode: String, CaseIterable, Codable { case shelf, list }
enum ShelfStyle: String, CaseIterable, Codable { case spines, covers }
enum Grouping: String, CaseIterable, Codable {
    case author, series, none
    var title: String {
        switch self {
        case .author: "Author"
        case .series: "Series"
        case .none: "Title"
        }
    }
}

enum SortKey: String, CaseIterable, Codable, Identifiable {
    case title, author, series, added, published, rating, lastRead
    var id: String { rawValue }
    var title: String {
        switch self {
        case .title: "Title"
        case .author: "Author"
        case .series: "Series"
        case .added: "Date Added"
        case .published: "Date Published"
        case .rating: "Rating"
        case .lastRead: "Last Read"
        }
    }
}

/// Small settings, in UserDefaults.
enum Prefs {
    nonisolated(unsafe) static let defaults = UserDefaults.standard

    @MainActor static func register() {
        defaults.register(defaults: [
            Key.importMode: ImportMode.copy.rawValue,
            Key.viewMode: ViewMode.shelf.rawValue,
            Key.shelfStyle: ShelfStyle.spines.rawValue,
            Key.grouping: Grouping.author.rawValue,
            Key.sort: SortKey.author.rawValue,
            Key.showCard: true,
            Key.showSidebar: true,
            Key.textSize: TextSize.standard.rawValue,
            Key.watchEnabled: false,
            Key.lookupCovers: true,
            Key.detectReaders: true,
        ])
    }

    enum Key {
        static let importMode = "importMode"
        static let libraryBookmark = "libraryFolderBookmark"
        static let watchBookmark = "watchFolderBookmark"
        static let watchEnabled = "watchFolderEnabled"
        static let viewMode = "viewMode"
        static let shelfStyle = "shelfStyle"
        static let grouping = "grouping"
        static let sort = "sort"
        static let sortAscending = "sortAscending"
        static let showCard = "showCard"
        static let showSidebar = "showSidebar"
        static let textSize = "textSize"
        static let lookupCovers = "lookupFetchCovers"
        static let detectReaders = "detectReaders"
        static let readerBookmarks = "readerBookmarks"
        static let readerSettings = "readerSettings"
    }
}

/// Security-scoped bookmarks for folders the person chose.
enum FolderBookmark {
    static func save(_ url: URL, key: String) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            Prefs.defaults.set(data, forKey: key)
        }
    }

    /// Resolves and starts access. The caller keeps the URL for the app's lifetime.
    static func resolve(key: String) -> URL? {
        guard let data = Prefs.defaults.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        if stale { save(url, key: key) }
        return url
    }

    static func clear(key: String) { Prefs.defaults.removeObject(forKey: key) }
}
