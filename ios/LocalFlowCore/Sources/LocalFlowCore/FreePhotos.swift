import Foundation

/// The photos that can be sent without paying. A photo counts once, when it is on a computer, however many
/// files it has and however often it is sent. Other files are free: only what the app would save in Photos counts.
public final class FreePhotos: @unchecked Sendable { // everything goes through `lock`
    public let limit: Int
    private let lock = NSLock()
    private let photos: SentRecord
    private var used: Int
    private var isPaid = false
    private let keep: @Sendable (Int) -> Void

    /// `file` tells which photos were counted. `used` is the number kept where deleting the app does not reach it;
    /// `keep` is called with the new one.
    public init(file: URL, limit: Int = 1000, used: Int = 0, keep: @escaping @Sendable (Int) -> Void) {
        self.limit = limit
        self.keep = keep
        photos = SentRecord(file: file)
        self.used = max(used, photos.count)
    }

    public var left: Int { lock.withLock { max(limit - used, 0) } }

    /// Nothing is counted while the person pays.
    public func setPaid(_ paid: Bool) { lock.withLock { isPaid = paid } }

    public func arrived(_ item: SendItem) {
        guard Self.counts(item) else { return }
        let photo = Self.photo(of: item)
        let now: Int? = lock.withLock {
            guard !isPaid, used < limit, !photos.contains(photo) else { return nil }
            photos.insert(photo)
            used += 1
            return used
        }
        if let now { keep(now) }
    }

    /// How many files of these are free whatever is left.
    public func others(_ items: [SendItem]) -> Int { items.count { !Self.counts($0) } }

    private static func counts(_ item: SendItem) -> Bool { item.pick == nil || Kinds.target(for: item.name ?? "") == .photos }

    private static func photo(of item: SendItem) -> String {
        item.assetID ?? (item.pick == nil ? item.id.uuidString : "file:\(item.name ?? ""):\(item.size ?? 0)") // chosen again it has another id
    }

    /// How many photos of these would be counted.
    public func count(_ items: [SendItem]) -> Int { Set(items.filter(Self.counts).map(Self.photo)).count { !photos.contains($0) } }

    /// The first photos of these that are still free, whole ones only, and every other file.
    public func part(of items: [SendItem]) -> [SendItem] {
        let left = left
        var new: Set<String> = []
        return items.filter {
            guard Self.counts($0) else { return true }
            let photo = Self.photo(of: $0)
            if photos.contains(photo) || new.contains(photo) { return true }
            guard new.count < left else { return false }
            new.insert(photo)
            return true
        }
    }
}
