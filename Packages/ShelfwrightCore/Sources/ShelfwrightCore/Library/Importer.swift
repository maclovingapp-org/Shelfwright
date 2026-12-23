import Foundation

public struct ImportProgress: Sendable {
    public var done: Int
    public var total: Int
    public var currentName: String
}

public struct ImportResult: Sendable {
    public var added: [Book] = []
    /// Files already in the library (same contents), with the book they match.
    public var duplicates: [(url: URL, book: Book)] = []
    public var protected: [Book] = []
    public var failed: [(url: URL, reason: String)] = []
    public var skippedUnsupported: Int = 0
}

/// Adds files and folders to the library: finds supported books, hashes them (identical files are
/// skipped), reads their details and covers, and stores them. Runs several files at once, off the main actor.
public struct Importer: Sendable {
    public let store: LibraryStore
    public var mode: ImportMode
    public var concurrency: Int

    public init(store: LibraryStore, mode: ImportMode, concurrency: Int = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))) {
        self.store = store
        self.mode = mode
        self.concurrency = concurrency
    }

    /// Supported book files inside `urls` (folders are searched recursively; hidden files skipped).
    public static func collectFiles(_ urls: [URL]) -> (books: [URL], unsupported: Int) {
        var result: [URL] = []
        var unsupported = 0
        let fm = FileManager.default
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = enumerator?.nextObject() as? URL {
                    if BookFormat.importableExtensions.contains(file.pathExtension.lowercased()) {
                        result.append(file)
                    } else if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                        unsupported += 1
                    }
                }
            } else if BookFormat.importableExtensions.contains(url.pathExtension.lowercased()) {
                result.append(url)
            } else {
                unsupported += 1
            }
        }
        return (result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }, unsupported)
    }

    public func run(_ urls: [URL], progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }) async -> ImportResult {
        let (files, unsupported) = Self.collectFiles(urls)
        var result = ImportResult()
        result.skippedUnsupported = unsupported
        let total = files.count
        var done = 0
        progress(ImportProgress(done: 0, total: total, currentName: ""))

        await withTaskGroup(of: ImportOutcome.self) { group in
            var iterator = files.makeIterator()
            func next() -> URL? { iterator.next() }
            let mode = self.mode
            let store = self.store
            func start(_ url: URL) {
                group.addTask {
                    if Task.isCancelled { return .cancelled }
                    return await Self.importOne(url, store: store, mode: mode)
                }
            }
            for _ in 0..<concurrency {
                guard let url = next() else { break }
                start(url)
            }
            while let outcome = await group.next() {
                done += 1
                switch outcome {
                case .added(let book):
                    result.added.append(book)
                    if book.isProtected { result.protected.append(book) }
                    progress(ImportProgress(done: done, total: total, currentName: book.title))
                case .duplicate(let url, let book):
                    result.duplicates.append((url, book))
                    progress(ImportProgress(done: done, total: total, currentName: url.lastPathComponent))
                case .failed(let url, let reason):
                    result.failed.append((url, reason))
                    progress(ImportProgress(done: done, total: total, currentName: url.lastPathComponent))
                case .cancelled:
                    break
                }
                if Task.isCancelled { group.cancelAll(); continue }
                if let url = next() { start(url) }
            }
        }
        return result
    }

    static func importOne(_ url: URL, store: LibraryStore, mode: ImportMode) async -> ImportOutcome {
        do {
            let hash = try LibraryStore.sha256(fileAt: url)
            if let existing = await store.book(withHash: hash) { return .duplicate(url, existing) }
            let inspected = try BookInspector.inspect(url)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            var bookmark: Data?
            if mode == .inPlace {
                bookmark = (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
                    ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
            }
            // A second check in case a parallel task added the same file a moment ago.
            if let existing = await store.book(withHash: hash) { return .duplicate(url, existing) }
            let book = try await store.add(inspected, from: url, mode: mode, hash: hash, size: size, bookmark: bookmark)
            return .added(book)
        } catch {
            return .failed(url, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

enum ImportOutcome: Sendable {
    case added(Book), duplicate(URL, Book), failed(URL, String), cancelled
}
