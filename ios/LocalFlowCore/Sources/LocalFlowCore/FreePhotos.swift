import Foundation

/// The photos that can be sent without paying. A photo counts once, when it is on a computer, however many
/// files it has and however often it is sent.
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
        let photo = Self.photo(of: item)
        let now: Int? = lock.withLock {
            guard !isPaid, used < limit, !photos.contains(photo) else { return nil }
            photos.insert(photo)
            used += 1
            return used
        }
        if let now { keep(now) }
    }

    private static func photo(of item: SendItem) -> String { item.assetID ?? item.id.uuidString }

    /// How many photos of these would be counted.
    public func count(_ items: [SendItem]) -> Int { Set(items.map(Self.photo)).count { !photos.contains($0) } }

    /// The first of these that are still free, whole photos only.
    public func part(of items: [SendItem]) -> [SendItem] {
        let left = left
        var new: Set<String> = []
        return items.filter {
            let photo = Self.photo(of: $0)
            if photos.contains(photo) || new.contains(photo) { return true }
            guard new.count < left else { return false }
            new.insert(photo)
            return true
        }
    }
}
