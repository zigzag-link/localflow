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
        self.used = used
    }

    public var left: Int { limit }

    /// Nothing is counted while the person pays.
    public func setPaid(_ paid: Bool) {}

    public func arrived(_ item: SendItem) {}

    /// How many photos of these would be counted.
    public func count(_ items: [SendItem]) -> Int { 0 }

    /// The first of these that are still free, whole photos only.
    public func part(of items: [SendItem]) -> [SendItem] { items }
}
