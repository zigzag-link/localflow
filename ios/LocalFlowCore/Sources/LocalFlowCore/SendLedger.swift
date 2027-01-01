import Foundation

public enum FileState: String, Codable, Sendable {
    /// Not in an offer. Its size may be known before it is prepared.
    case picked
    /// The app was closed before this item was prepared, and the picker's hold on it is gone.
    case needsReselect
    /// Not in an offer, a copy is on the disk.
    case prepared
    /// In an offer the PC accepted; the copy may still have to be made.
    case offered
    case uploading
    /// Sent, but the answer got lost. The PC's receipt decides.
    case ambiguous
    case sent, failed, canceled

    public var isFinished: Bool { self == .sent || self == .canceled || self == .failed || self == .needsReselect }
}

/// A file of the Files app: which of the choices it came with, and its place inside that folder. Empty: the choice itself.
public struct Pick: Codable, Sendable, Equatable {
    public let root: UUID
    public let path: String
    public init(root: UUID, path: String) { self.root = root; self.path = path }
}

public struct SendItem: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    /// Which source it came from, while the app runs.
    public var batch: UUID
    public var assetID: String?
    /// Which file of a library photo this is. Such an item can be prepared again at any time.
    public var part: Int?
    /// A file that was not chosen in the photo library. It can be prepared again as well.
    public var pick: Pick?
    /// Where `SharedInbox` has the copy, when another app shared it.
    public var shared: String?
    /// The folder it goes to on the PC.
    public var folder: String?
    /// What "already sent" is remembered by.
    public var key: String?
    public var name: String?
    public var size: Int64?
    /// Only in iCloud, or slow to load: goes after all others.
    public var isLate = false
    public var wireName: String?
    /// Inside the folder for prepared files.
    public var localFile: String?
    public var offerID: String?
    public var row: Int?
    public var state = FileState.picked
    public var attempts = 0
    /// Offers in which its own upload went wrong. Not those that were stopped.
    public var rounds = 0
    public var problem: String?

    public init(id: UUID = UUID(), batch: UUID, assetID: String? = nil, part: Int? = nil, key: String? = nil, name: String? = nil, size: Int64? = nil) {
        self.id = id
        self.batch = batch
        self.assetID = assetID
        self.part = part
        self.key = key
        self.name = name
        self.size = size
    }

    /// Its source is still known when the app was closed.
    var canBePreparedAgain: Bool { part != nil || pick != nil }
    /// What it goes back to when it is not in an offer any more.
    var stateOutsideOffers: FileState { localFile != nil ? .prepared : canBePreparedAgain ? .picked : .needsReselect }
    /// What the PC makes its place from.
    var place: String { [folder, name ?? "file"].compactMap { $0 }.joined(separator: "/") }
}

/// Every file of a send, kept on disk so that nothing is sent twice after a relaunch.
/// Counts and finds items without going through all of them: there may be tens of thousands.
/// Not thread-safe: it belongs to the send engine.
public final class SendLedger {
    enum Kind: Int, CaseIterable {
        case offerable, toMeasure, toMeasureLate, toPrepare, toPrepareLate, toUpload, uploading, ambiguous, open, onDisk, sent, failed, needsReselect, canceled, late

        func holds(_ i: SendItem) -> Bool {
            switch self {
            case .offerable: i.state == .prepared || (i.state == .picked && i.size != nil && i.name != nil)
            case .toMeasure: i.state == .picked && i.size == nil && !i.isLate
            case .toMeasureLate: i.state == .picked && i.size == nil && i.isLate
            case .toPrepare: i.state == .offered && i.localFile == nil && !i.isLate
            case .toPrepareLate: i.state == .offered && i.localFile == nil && i.isLate
            case .toUpload: i.state == .offered && i.localFile != nil
            case .uploading: i.state == .uploading
            case .ambiguous: i.state == .ambiguous
            case .open: !i.state.isFinished
            case .onDisk: !i.state.isFinished && i.localFile != nil
            case .sent: i.state == .sent
            case .failed: i.state == .failed
            case .needsReselect: i.state == .needsReselect
            case .canceled: i.state == .canceled
            case .late: !i.state.isFinished && i.isLate && i.localFile == nil
            }
        }
    }

    public private(set) var items: [SendItem] = []
    private var position: [UUID: Int] = [:]
    private var counts = [Int](repeating: 0, count: Kind.allCases.count)
    private var hints = [Int](repeating: 0, count: Kind.allCases.count) // nothing of the kind before this place
    private(set) var bytesSent: Int64 = 0
    private(set) var bytesOnDisk: Int64 = 0
    private(set) var bytesTotal: Int64 = 0
    private(set) var unmeasured = 0
    private let file: URL
    private let writer = Writer()
    private var version = 0

    /// Writes one state at a time and never an older one over a newer one.
    private final class Writer: @unchecked Sendable {
        private let lock = NSLock()
        private var written = 0
        func write(_ items: [SendItem], version: Int, to file: URL) throws {
            try lock.withLock {
                guard version > written else { return }
                try SendLedger.writeProtected(JSONEncoder().encode(items), to: file)
                written = version
            }
        }
    }

    public init(file: URL, preparedFolder: URL) {
        self.file = file
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([SendItem].self, from: data) else { return }
        items = saved.map { item in
            var item = item
            if let local = item.localFile, !FileManager.default.fileExists(atPath: preparedFolder.appending(path: local).path) { item.localFile = nil }
            switch item.state {
            case .offered, .uploading, .ambiguous: item.state = .ambiguous
            case .picked, .prepared: item.state = item.stateOutsideOffers
            default: break
            }
            return item
        }
        index()
    }

    func count(_ kind: Kind) -> Int { counts[kind.rawValue] }

    /// The first item of the kind that is not larger than `room`, in the order the files were chosen.
    func first(_ kind: Kind, except busy: Set<UUID> = [], room: Int64 = .max) -> SendItem? {
        guard count(kind) > 0 else { return nil }
        var i = hints[kind.rawValue]
        var isStart = true
        while i < items.count {
            if kind.holds(items[i]) {
                if isStart { hints[kind.rawValue] = i; isStart = false }
                if !busy.contains(items[i].id), items[i].size ?? 0 <= room { return items[i] }
            }
            i += 1
        }
        return nil
    }

    func all(_ kind: Kind, limit: Int = .max) -> [SendItem] {
        guard count(kind) > 0 else { return [] }
        return Array(items[hints[kind.rawValue]...].lazy.filter(kind.holds).prefix(min(limit, count(kind))))
    }

    public func add(_ new: [SendItem]) {
        items += new
        index()
    }

    public func update(_ id: UUID, _ change: (inout SendItem) -> Void) {
        guard let i = position[id] else { return }
        let old = items[i]
        change(&items[i])
        count(old, -1)
        count(items[i], 1)
        for kind in Kind.allCases where hints[kind.rawValue] > i && kind.holds(items[i]) { hints[kind.rawValue] = i }
    }

    public subscript(id: UUID) -> SendItem? { position[id].map { items[$0] } }

    public func remove(where isGone: (SendItem) -> Bool) {
        items.removeAll(where: isGone)
        index()
    }

    public func save() throws { try saving()() }

    /// The state of now, to be written wherever there is time for it.
    func saving() -> @Sendable () throws -> Void {
        version += 1
        let items = items, version = version, file = file, writer = writer
        return { try writer.write(items, version: version, to: file) }
    }

    private func index() {
        position = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) })
        counts = counts.map { _ in 0 }
        hints = hints.map { _ in 0 }
        bytesSent = 0
        bytesOnDisk = 0
        bytesTotal = 0
        unmeasured = 0
        for item in items { count(item, 1) }
    }

    private func count(_ item: SendItem, _ by: Int) {
        for kind in Kind.allCases where kind.holds(item) { counts[kind.rawValue] += by }
        let size = Int64(by) * (item.size ?? 0)
        if item.state == .sent { bytesSent += size }
        if item.state != .canceled { bytesTotal += size }
        if item.localFile != nil, !item.state.isFinished { bytesOnDisk += size }
        if item.size == nil, !item.state.isFinished { unmeasured += by }
    }

    static func writeProtected(_ data: Data, to file: URL) throws {
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}
