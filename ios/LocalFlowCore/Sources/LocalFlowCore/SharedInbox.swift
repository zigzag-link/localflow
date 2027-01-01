import Foundation

/// What other apps shared with LocalFlow, until it is on the computer. The share sheet fills it and the app empties it,
/// each in a process of its own, so nothing shows before all of it is whole: what was canceled must not be sent.
public struct SharedInbox: Sendable {
    private let folder: URL

    public init(folder: URL) { self.folder = folder }

    public struct Entry: Sendable, Equatable {
        public let id: String
        /// A file or a folder.
        public let file: URL
    }

    /// Keeps a copy that nobody sees before `show`. `isTemporary`: iOS deletes the file anyway, so it is moved.
    public func add(_ file: URL, name: String, isTemporary: Bool) throws -> String {
        let id = String(format: "%017.0f-", Date().timeIntervalSince1970 * 1_000_000) + UUID().uuidString // in the order they came
        let half = folder.appending(path: "." + id), place = half.appending(path: (name as NSString).lastPathComponent)
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        do {
            if isTemporary { try FileManager.default.moveItem(at: file, to: place) } else { try FileManager.default.copyItem(at: file, to: place) }
            #if os(iOS)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: place.path)
            #endif
            return id
        } catch {
            try? FileManager.default.removeItem(at: half)
            throw error
        }
    }

    public func show(_ ids: [String]) {
        for id in ids { try? FileManager.default.moveItem(at: folder.appending(path: "." + id), to: folder.appending(path: id)) }
    }

    /// Oldest first. Hidden ones that are more than a day old were left by a share sheet that died.
    public func entries(now: Date = Date()) -> [Entry] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for half in names where half.hasPrefix(".") {
            if let time = Double(half.dropFirst().prefix(17)), now.timeIntervalSince1970 - time / 1_000_000 > 86_400 { try? FileManager.default.removeItem(at: folder.appending(path: half)) }
        }
        return names.filter { !$0.hasPrefix(".") }.compactMap { id in
            let place = folder.appending(path: id)
            guard let name = (try? FileManager.default.contentsOfDirectory(atPath: place.path))?.first(where: { !$0.hasPrefix(".") }) else {
                try? FileManager.default.removeItem(at: place)
                return nil
            }
            return Entry(id: id, file: place.appending(path: name))
        }
    }

    /// The copy of this file is not needed any more. Other files of the same folder stay.
    public func remove(_ item: SendItem) {
        guard let id = item.shared, let pick = item.pick else { return }
        let entry = folder.appending(path: id)
        // by its name on the disk: the computer gets the composed one
        guard let root = (try? FileManager.default.contentsOfDirectory(atPath: entry.path))?.first(where: { !$0.hasPrefix(".") }) else { return discard(id) }
        try? FileManager.default.removeItem(at: entry.appending(path: pick.path.isEmpty ? root : root + "/" + pick.path))
        let rest = FileManager.default.enumerator(at: entry, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)?.contains { found in
            (found as? URL).flatMap { try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile } == true
        }
        if rest != true { discard(id) }
    }

    /// Deletes everything that was shared at once with it.
    public func discard(_ id: String) {
        for name in [id, "." + id] { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }
}
