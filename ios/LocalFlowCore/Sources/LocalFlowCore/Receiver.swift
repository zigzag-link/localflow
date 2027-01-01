import Foundation

/// Where a file from the computer goes.
public enum SaveTarget: String, Codable, Sendable { case photos, files }

public enum Kinds {
    private static let photos: Set = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif"]
    private static let videos: Set = ["mp4", "mov", "m4v"]
    private static let audio: Set = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"]

    public static func target(for name: String) -> SaveTarget { photos.contains(ext(name)) || isVideo(name) ? .photos : .files }
    public static func isVideo(_ name: String) -> Bool { videos.contains(ext(name)) }
    /// Plays in the app.
    public static func isAudio(_ name: String) -> Bool { audio.contains(ext(name)) }

    private static func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
}

/// What became of a file that was saved.
public struct Saved: Codable, Sendable {
    /// Why a photo is in Files.
    public enum Detour: String, Codable, Sendable { case noAccess, refused }
    public var target: SaveTarget
    /// Its place inside the folder that the Files app shows.
    public var fileName: String?
    public var detour: Detour?
    /// What Photos calls it.
    public var assetID: String?

    public init(target: SaveTarget, fileName: String? = nil, detour: Detour? = nil, assetID: String? = nil) { self.target = target; self.fileName = fileName; self.detour = detour; self.assetID = assetID }
}

public protocol FileSaver: Sendable {
    /// Returns once the file is safe: the computer then takes it off its list. `about` hears where it will be, just before.
    func save(_ part: URL, name: String, to target: SaveTarget, about: @escaping @Sendable (Saved) -> Void) async throws -> Saved
    /// Looks for something `about` was told. False when that cannot be seen: a file twice is better than none.
    func isThere(_ saved: Saved) async -> Bool
}

/// A file on its way from the computer.
public struct Incoming: Sendable, Equatable, Identifiable {
    public let id, name: String
    public let size: Int64
    public var received: Int64
    public init(id: String, name: String, size: Int64, received: Int64) { self.id = id; self.name = name; self.size = size; self.received = received }
}

public struct NotReceived: Sendable, Equatable, Identifiable {
    public enum Reason: Sendable { case phoneFull, gone, other }
    public let id, name: String
    public let reason: Reason
    public init(id: String, name: String, reason: Reason) { self.id = id; self.name = name; self.reason = reason }
}

public struct ReceiveState: Sendable, Equatable {
    public var current: [Incoming] = []
    /// Known, but their turn did not come yet.
    public var waiting = 0
    public var failed: [NotReceived] = []
    /// What arrived, newest first.
    public var items: [ReceivedItem] = []
    public var isActive: Bool { !current.isEmpty || waiting > 0 }
    public init() {}
}

/// Takes the files the computer has for this phone: load, save, and only then tell the computer.
public actor Receiver {
    static let maxTries = 3, atOnce = 2
    /// Left free on the phone.
    static let reserve: Int64 = 200_000_000

    private let link: any PCLink
    private let saver: any FileSaver
    private let parts: URL
    /// A note for each file that is being saved, in case the app dies before it is in `store`.
    private let notes: URL
    private let freeSpace: @Sendable () -> Int64
    private let every: Duration
    private var store: ReceivedStore
    private var isBusy = false
    private var current: [OutboxFile] = []
    /// Their turn did not come yet.
    private var queue: [OutboxFile] = []
    /// Started, or already here, since `pollOnce` began.
    private var seen: Set<String> = []
    private var troubles: [String: (file: OutboxFile, tries: Int, reason: NotReceived.Reason)] = [:]
    private let meter = Meter()
    /// Something to show has changed.
    public nonisolated let changes: AsyncStream<Void>
    private nonisolated let changed: AsyncStream<Void>.Continuation

    /// `folder` is the receiver's own. Parts of an earlier run are deleted: the file may have been changed since.
    public init(link: any PCLink, saver: any FileSaver, folder: URL, every: Duration = .seconds(3), freeSpace: @escaping @Sendable () -> Int64 = { .max }) {
        self.link = link
        self.saver = saver
        self.freeSpace = freeSpace
        self.every = every
        let all = folder.appending(path: "parts")
        try? FileManager.default.removeItem(at: all)
        parts = all.appending(path: UUID().uuidString) // an earlier receiver may still be deleting its own
        try? FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        notes = folder.appending(path: "saving")
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        store = ReceivedStore(file: folder.appending(path: "received.json"))
        (changes, changed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        changed.yield()
    }

    public var state: ReceiveState {
        var s = ReceiveState()
        s.current = current.map { Incoming(id: $0.id, name: $0.name, size: $0.size, received: meter[$0.id]) }
        s.waiting = queue.count
        s.failed = troubles.values.filter { isOver($0.tries) }.map { NotReceived(id: $0.file.id, name: $0.file.name, reason: $0.reason) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        s.items = store.items
        return s
    }

    /// Takes everything the computer has. While that goes on it is asked again and again: a long video must not hide
    /// what was added after it.
    public func pollOnce() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false; queue = []; seen = []; changed.yield() }
        await readNotes()
        guard let listed = try? await link.outbox() else { return }
        let ids = Set(listed.map(\.id)), saved = store.unconfirmed + store.told.filter(ids.contains)
        seen = Set(saved) // these are here: also one confirmed just now is still on this list
        for id in saved { if ids.contains(id) { await confirm(id) } else { store.confirmed(id) } }
        let wanted = Set(listed.map { part(of: $0).lastPathComponent })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: parts.path)) ?? [] where !wanted.contains(name) {
            try? FileManager.default.removeItem(at: parts.appending(path: name))
        }
        take(listed)
        await withTaskGroup(of: Step.self) { group in
            var running = 0, isLost = false
            func start() {
                while running < Self.atOnce, !queue.isEmpty {
                    let file = queue.removeFirst()
                    seen.insert(file.id)
                    running += 1
                    group.addTask { .ended(goesOn: await self.receive(file)) }
                }
            }
            func askLater() {
                group.addTask { [link, every] in
                    try? await Task.sleep(for: every)
                    return .listed(Task.isCancelled ? nil : try? await link.outbox())
                }
            }
            start()
            if running > 0 { askLater() }
            while let step = await group.next() {
                switch step {
                case .ended(let goesOn):
                    running -= 1
                    if !goesOn || Task.isCancelled { isLost = true; queue = [] }
                case .listed(let new):
                    if let new, !isLost, running > 0 { take(new) }
                    if running > 0 { askLater() }
                }
                start()
                if running == 0 { group.cancelAll() } // only the question is left
            }
        }
    }

    private enum Step: Sendable { case ended(goesOn: Bool), listed([OutboxFile]?) }

    /// What is on the computer's list and not here, on its way, or given up.
    private func take(_ listed: [OutboxFile]) {
        let ids = Set(listed.map(\.id))
        for id in troubles.keys where !ids.contains(id) { troubles[id] = nil }
        queue = listed.filter { !seen.contains($0.id) && !isOver(troubles[$0.id]?.tries ?? 0) }
        changed.yield()
    }

    public func retryFailed() {
        troubles = [:]
        changed.yield()
    }

    /// The files stay where they are.
    public func clearHistory() {
        store.clear()
        changed.yield()
    }

    /// The parts of files that did not come whole are of no use without this computer.
    public func leave() { try? FileManager.default.removeItem(at: parts) }

    /// False when the computer does not answer: the others need not try.
    private func receive(_ file: OutboxFile) async -> Bool {
        current.append(file)
        let part = part(of: file), before = Self.size(of: part)
        meter[file.id] = before
        changed.yield()
        defer {
            current.removeAll { $0.id == file.id }
            meter[file.id] = 0
            changed.yield()
        }
        do {
            // The other one on its way still needs its room.
            let others = current.reduce(Int64(0)) { $1.id == file.id ? $0 : $0 + max($1.size - meter[$1.id], 0) }
            guard freeSpace() - Self.reserve - others > file.size - before else { throw CocoaError(.fileWriteOutOfSpace) }
            try await link.download(file, to: part) { [meter, changed] received in
                meter[file.id] = received
                changed.yield()
            }
        } catch PCError.unreachable {
            // Each try goes on where the last one stopped. Only a file that gets no further is in trouble.
            if Self.size(of: part) <= before { failed(file, .other) }
            return false
        } catch is CancellationError { return false } catch PCError.unauthorized { return false } catch {
            try? FileManager.default.removeItem(at: part)
            failed(file, Self.isFull(error) ? .phoneFull : error as? PCError == .notFound ? .gone : .other)
            return true
        }
        let saved: Saved, note = notes.appending(path: "\(part.deletingPathExtension().lastPathComponent).json")
        defer { try? FileManager.default.removeItem(at: note) }
        do {
            saved = try await saver.save(part, name: file.name, to: Kinds.target(for: file.name)) { place in
                try? SendLedger.writeProtected(JSONEncoder().encode(Note(file: file, saved: place)), to: note)
            }
        } catch {
            try? FileManager.default.removeItem(at: part)
            failed(file, Self.isFull(error) ? .phoneFull : .other)
            return true
        }
        try? FileManager.default.removeItem(at: part)
        troubles[file.id] = nil
        arrived(file, saved)
        await confirm(file.id)
        return true
    }

    private func arrived(_ file: OutboxFile, _ saved: Saved) {
        store.add(ReceivedItem(name: ((saved.fileName ?? file.name) as NSString).lastPathComponent, size: file.size, target: saved.target, fileName: saved.fileName, detour: saved.detour), waitingFor: file.id)
    }

    private struct Note: Codable { let file: OutboxFile, saved: Saved }

    /// What an app that died was saving: it may have got there.
    private func readNotes() async {
        for url in (try? FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? [] {
            if let note = try? JSONDecoder().decode(Note.self, from: Data(contentsOf: url)), !store.unconfirmed.contains(note.file.id), !store.told.contains(note.file.id),
               await saver.isThere(note.saved) { arrived(note.file, note.saved) }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Without this the computer would offer the file again, so it is tried until it gets through.
    private func confirm(_ id: String) async {
        do { try await link.ack(id: id) } catch PCError.notFound {} catch { return }
        store.confirmed(id)
    }

    private func failed(_ file: OutboxFile, _ reason: NotReceived.Reason) {
        let tries = reason == .phoneFull ? Self.maxTries : (troubles[file.id]?.tries ?? 0) + 1 // a full phone does not change by itself
        troubles[file.id] = (file, tries, reason)
        seen.remove(file.id)
    }

    private func isOver(_ tries: Int) -> Bool { tries >= Self.maxTries }

    /// Photos wants to see what kind of file it is.
    private func part(of file: OutboxFile) -> URL {
        let name = file.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file", ext = (file.name as NSString).pathExtension
        return parts.appending(path: ext.isEmpty || ext.utf8.count > 20 ? name : "\(name).\(ext)")
    }

    static func size(of file: URL) -> Int64 {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return 0 }
        defer { try? handle.close() }
        return Int64((try? handle.seekToEnd()) ?? 0)
    }

    private static func isFull(_ error: any Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain, e.code == Int(ENOSPC) { return true }
        return e.underlyingErrors.contains(where: isFull)
    }
}

/// How much of each file is here. Written by the network's own thread.
private final class Meter: @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()
    private var bytes: [String: Int64] = [:]

    subscript(id: String) -> Int64 {
        get { lock.withLock { bytes[id] ?? 0 } }
        set { lock.withLock { bytes[id] = newValue == 0 ? nil : newValue } }
    }
}
