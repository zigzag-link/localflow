import Foundation

/// Files and folders chosen in the Files app. They stay where they are until it is their turn, and a bookmark finds
/// them again after the app was closed.
public final class PickedFiles: ItemSource, @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()
    private let file: URL
    private var bookmarks: [String: Data]
    /// As the picker gave them: a place without bookmarks still works for as long as the app runs.
    private var open: [UUID: URL] = [:]

    public init(file: URL) {
        self.file = file
        bookmarks = (try? JSONDecoder().decode([String: Data].self, from: Data(contentsOf: file))) ?? [:]
    }

    public enum Failure: Error { case gone, notAFile }

    /// Forgets what was chosen before.
    public func clear() {
        lock.withLock { bookmarks = [:]; open = [:] }
        try? FileManager.default.removeItem(at: file)
    }

    /// Forgets where these are, and nothing else.
    public func forget(_ items: [SendItem]) {
        let roots = Set(items.compactMap(\.pick?.root))
        guard !roots.isEmpty else { return }
        for root in roots { lock.withLock { open[root] = nil; bookmarks[root.uuidString] = nil } }
        save()
    }

    private func save() {
        let all = lock.withLock { bookmarks }
        try? SendLedger.writeProtected(JSONEncoder().encode(all), to: file)
    }

    public func add(_ chosen: [URL]) -> [SendItem] { each(chosen).flatMap { $0 } }

    /// Every file of each that was chosen, with its name and size. Takes a moment for a large folder.
    public func each(_ chosen: [URL]) -> [[SendItem]] {
        let batch = UUID()
        defer { save() }
        return chosen.map { url in
            var items: [SendItem] = []
            let root = UUID(), isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            let bookmark = try? url.bookmarkData()
            lock.withLock { open[root] = url; bookmarks[root.uuidString] = bookmark }
            func add(_ path: String, _ name: String, in folder: String?, _ size: Int64?) {
                var item = SendItem(batch: batch, name: name.precomposedStringWithCanonicalMapping, size: size)
                item.pick = Pick(root: root, path: path)
                item.folder = folder?.precomposedStringWithCanonicalMapping
                items.append(item)
            }
            /// A folder that cannot be read is named among the files that were not sent.
            func walk(_ path: String, _ name: String, in parent: String?) {
                let folder = path.isEmpty ? url : url.appending(path: path), place = [parent, name].compactMap { $0 }.joined(separator: "/")
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return add(path, name, in: parent, nil) }
                for found in names.sorted() {
                    var name = found
                    if name.hasPrefix(".") { // hidden, or a stand-in for a file that is only in iCloud
                        guard name.hasSuffix(".icloud"), name.count > 8 else { continue }
                        name = String(name.dropFirst().dropLast(7))
                    }
                    let path = path.isEmpty ? name : "\(path)/\(name)"
                    let about = try? url.appending(path: path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                    if about?.isSymbolicLink == true { continue }
                    if about?.isDirectory == true { walk(path, name, in: place) } else { add(path, name, in: place, about?.fileSize.map { Int64($0) }) }
                }
            }
            let about = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .localizedNameKey])
            // The folder of an app is "Documents" on the disk, and has the app's name in Files.
            if about?.isDirectory == true { walk("", (about?.localizedName ?? url.lastPathComponent).replacingOccurrences(of: "/", with: "-"), in: nil) } else { add("", url.lastPathComponent, in: nil, about?.fileSize.map { Int64($0) }) }
            return items
        }
    }

    private func place(of root: UUID) -> URL? {
        lock.withLock {
            if let url = open[root] { return url }
            var isStale = false
            guard let data = bookmarks[root.uuidString], let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale) else { return nil }
            open[root] = url
            return url
        }
    }

    public func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        guard let pick = item.pick, let root = place(of: pick.root) else { throw Failure.gone }
        let isOpen = root.startAccessingSecurityScopedResource()
        defer { if isOpen { root.stopAccessingSecurityScopedResource() } }
        let source = pick.path.isEmpty ? root : root.appending(path: pick.path)
        if !mayDownload, try source.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus == .notDownloaded { throw OnlyInCloud() }
        let copy = folder.appending(path: item.id.uuidString)
        // Another app may be writing to it, and what is only in a cloud is loaded first. Both block the thread.
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    var refused: NSError?, result = Result<Void, any Error>.failure(Failure.gone)
                    coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &refused) { url in
                        result = Result { try Self.copy(url, to: copy) }
                    }
                    if let refused { result = .failure(refused) }
                    done.resume(with: result)
                }
            }
        } onCancel: { coordinator.cancel() }
        return PreparedFile(file: copy, suggestedName: item.name)
    }

    /// Takes no room where the phone can share the bytes with the original. A copy goes on after a stop, so each has a
    /// name of its own until it is whole: one that fails late must not take the next one with it.
    private static func copy(_ file: URL, to copy: URL) throws {
        guard try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { throw Failure.notAFile }
        let half = copy.appendingPathExtension(UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: file, to: half)
            guard rename(half.path, copy.path) == 0 else { throw CocoaError(.fileWriteUnknown) } // in one step, also over an older one
        } catch {
            try? FileManager.default.removeItem(at: half)
            throw error
        }
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: copy.path)
        #endif
    }
}
