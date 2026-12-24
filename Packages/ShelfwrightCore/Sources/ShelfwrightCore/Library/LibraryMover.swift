import Foundation

/// Copies the library's books to another folder. The old folder is left as it was.
public enum LibraryMover {
    /// Stops at the first problem, so the library only switches to a folder that has every book. Files that are
    /// already there with the same contents are left alone: an interrupted move can be started again.
    public static func copyBooks(from old: URL, to new: URL) throws {
        let fm = FileManager.default
        let source = old.resolvingSymlinksInPath().standardizedFileURL, destination = new.resolvingSymlinksInPath().standardizedFileURL
        guard source != destination else { return }
        // Listed first: the new folder may be inside the old one, and must not be copied into itself.
        var files: [String] = []
        let enumerator = fm.enumerator(atPath: source.path)
        while let relative = enumerator?.nextObject() as? String {
            guard !(relative as NSString).lastPathComponent.hasPrefix(".") else { continue }
            let url = source.appendingPathComponent(relative)
            if url.path == destination.path { enumerator?.skipDescendants(); continue }
            if enumerator?.fileAttributes?[.type] as? FileAttributeType == .typeRegular { files.append(relative) }
        }
        for relative in files {
            let from = source.appendingPathComponent(relative), to = destination.appendingPathComponent(relative)
            if fm.fileExists(atPath: to.path) {
                guard fm.contentsEqual(atPath: from.path, andPath: to.path) else { throw LibraryError.differentFileInTheWay(relative) }
                continue
            }
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let partial = to.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
            do {
                try fm.copyItem(at: from, to: partial)
                try fm.moveItem(at: partial, to: to)
            } catch {
                try? fm.removeItem(at: partial)
                throw error
            }
        }
    }
}
