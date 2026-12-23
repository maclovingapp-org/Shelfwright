import AppKit
import CoreServices
import ShelfwrightCore

/// Watches for e-readers being plugged in and out (mount notifications, no polling). A sandboxed app
/// can't look inside a disk until the person allows it once; after that a bookmark remembers it.
@MainActor
@Observable
final class DeviceMonitor {
    /// Readers Shelfwright can use now.
    private(set) var readers: [ReaderDevice] = []
    /// Disks that look like readers but haven't been allowed yet.
    private(set) var waiting: [(url: URL, name: String)] = []
    private var accessed: [String: URL] = [:]
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    func refresh() {
        guard Prefs.defaults.bool(forKey: Prefs.Key.detectReaders) else {
            readers = []
            waiting = []
            return
        }
        let saved = Prefs.defaults.dictionary(forKey: Prefs.Key.readerBookmarks) as? [String: Data] ?? [:]
        var found: [ReaderDevice] = []
        var pending: [(URL, String)] = []
        for (url, name) in DeviceDetector.candidateVolumes() {
            let id = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? url.path
            if let accessedURL = accessed[id] ?? resolve(saved[id]) {
                accessed[id] = accessedURL
                if let device = DeviceDetector.identify(root: accessedURL, volumeName: name) {
                    found.append(ReaderDevice(id: id, name: name, root: accessedURL, kind: device.kind, booksFolderName: device.booksFolderName))
                }
            } else if Self.looksLikeReader(name) {
                pending.append((url, name))
            }
        }
        // Folders the person added by hand (for readers that mount oddly).
        for (id, data) in saved where id.hasPrefix("/") && !found.contains(where: { $0.id == id }) {
            if let url = accessed[id] ?? resolve(data), let device = DeviceDetector.identify(root: url) {
                accessed[id] = url
                found.append(ReaderDevice(id: id, name: device.name, root: url, kind: device.kind, booksFolderName: device.booksFolderName))
            }
        }
        readers = found.sorted { $0.name < $1.name }
        waiting = pending
    }

    static func looksLikeReader(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["kobo", "kindle", "pocketbook", "nook", "tolino", "boox", "reader", "ebook", "e-book"].contains { n.contains($0) } || name.uppercased().hasPrefix("PB")
    }

    private func resolve(_ data: Data?) -> URL? {
        guard let data else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        return url
    }

    /// Remembers a disk the person allowed through an open panel. Returns the reader, or nil if the
    /// disk isn't laid out like one.
    @discardableResult
    func allow(_ url: URL) -> ReaderDevice? {
        let id = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString).flatMap { uuid -> String? in
            // A volume's root gets the volume's id; any other folder is remembered by path.
            let isRoot = (try? url.resourceValues(forKeys: [.isVolumeKey]).isVolume) ?? false
            return isRoot ? uuid : nil
        } ?? url.path
        _ = url.startAccessingSecurityScopedResource()
        guard DeviceDetector.identify(root: url) != nil else { return nil }
        var saved = Prefs.defaults.dictionary(forKey: Prefs.Key.readerBookmarks) as? [String: Data] ?? [:]
        saved[id] = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        Prefs.defaults.set(saved, forKey: Prefs.Key.readerBookmarks)
        accessed[id] = url
        refresh()
        return readers.first { $0.id == id }
    }

    func forget(_ device: ReaderDevice) {
        var saved = Prefs.defaults.dictionary(forKey: Prefs.Key.readerBookmarks) as? [String: Data] ?? [:]
        saved[device.id] = nil
        Prefs.defaults.set(saved, forKey: Prefs.Key.readerBookmarks)
        accessed[device.id]?.stopAccessingSecurityScopedResource()
        accessed[device.id] = nil
        refresh()
    }

    func eject(_ device: ReaderDevice) throws {
        accessed[device.id]?.stopAccessingSecurityScopedResource()
        accessed[device.id] = nil
        try NSWorkspace.shared.unmountAndEjectDevice(at: device.root)
    }
}

/// Watches a folder for new book files (FSEvents), so books saved there are added on their own.
final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.macloving.shelfwright.watch")
    private let handler: @Sendable ([URL]) -> Void
    private var pending = Set<URL>()
    private var flush: DispatchWorkItem?

    init(handler: @escaping @Sendable ([URL]) -> Void) {
        self.handler = handler
    }

    func start(_ folder: URL) {
        stop()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var urls: [URL] = []
            for i in 0..<count {
                let f = flags[i]
                guard f & UInt32(kFSEventStreamEventFlagItemIsFile) != 0,
                      f & UInt32(kFSEventStreamEventFlagItemRemoved) == 0 else { continue }
                let url = URL(fileURLWithPath: list[i])
                if BookFormat.importableExtensions.contains(url.pathExtension.lowercased()), !url.lastPathComponent.hasPrefix(".") {
                    urls.append(url)
                }
            }
            watcher.enqueue(urls)
        }
        stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                     UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    /// Waits until files stop changing for two seconds (a download or copy has finished).
    private func enqueue(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pending.formUnion(urls)
        flush?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let ready = self.pending.filter { FileManager.default.fileExists(atPath: $0.path) }
            self.pending.removeAll()
            if !ready.isEmpty { self.handler(Array(ready)) }
        }
        flush = work
        queue.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
    }

    deinit { stop() }
}
