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
public struct Saved: Sendable {
    /// Why a photo is in Files.
    public enum Detour: String, Codable, Sendable { case noAccess, refused }
    public var target: SaveTarget
    /// Its place inside the folder that the Files app shows.
    public var fileName: String?
    public var detour: Detour?

    public init(target: SaveTarget, fileName: String? = nil, detour: Detour? = nil) { self.target = target; self.fileName = fileName; self.detour = detour }
}

public protocol FileSaver: Sendable {
    /// Returns once the file is safe: the computer then takes it off its list.
    func save(_ part: URL, name: String, to target: SaveTarget) async throws -> Saved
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
    private let freeSpace: @Sendable () -> Int64
    private var store: ReceivedStore
    private var isBusy = false
    private var current: [OutboxFile] = []
    private var waiting = 0
    private var troubles: [String: (file: OutboxFile, tries: Int, reason: NotReceived.Reason)] = [:]
    private let meter = Meter()
    /// Something to show has changed.
    public nonisolated let changes: AsyncStream<Void>
    private nonisolated let changed: AsyncStream<Void>.Continuation

    /// `folder` is the receiver's own. Parts of an earlier run are deleted: the file may have been changed since.
    public init(link: any PCLink, saver: any FileSaver, folder: URL, freeSpace: @escaping @Sendable () -> Int64 = { .max }) {
        self.link = link
        self.saver = saver
        self.freeSpace = freeSpace
        let all = folder.appending(path: "parts")
        try? FileManager.default.removeItem(at: all)
        parts = all.appending(path: UUID().uuidString) // an earlier receiver may still be deleting its own
        try? FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        store = ReceivedStore(file: folder.appending(path: "received.json"))
        (changes, changed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        changed.yield()
    }

    public var state: ReceiveState {
        var s = ReceiveState()
        s.current = current.map { Incoming(id: $0.id, name: $0.name, size: $0.size, received: meter[$0.id]) }
        s.waiting = waiting
        s.failed = troubles.values.filter { isOver($0.tries) }.map { NotReceived(id: $0.file.id, name: $0.file.name, reason: $0.reason) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        s.items = store.items
        return s
    }

    /// Asks the computer once, and takes everything it has.
    public func pollOnce() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false; waiting = 0; changed.yield() }
        guard let listed = try? await link.outbox() else { return }
        let ids = Set(listed.map(\.id))
        for id in store.unconfirmed { if ids.contains(id) { await confirm(id) } else { store.confirmed(id) } }
        for id in troubles.keys where !ids.contains(id) { drop(id) }
        var rest = listed.filter { !store.unconfirmed.contains($0.id) && !isOver(troubles[$0.id]?.tries ?? 0) }[...]
        waiting = rest.count
        await withTaskGroup(of: Bool.self) { group in
            func next() {
                guard let file = rest.popFirst() else { return }
                group.addTask { await self.receive(file) }
            }
            for _ in 0..<Self.atOnce { next() }
            for await goesOn in group {
                if goesOn, !Task.isCancelled { next() } else { rest = [] }
            }
        }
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
        waiting = max(waiting - 1, 0)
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
            guard freeSpace() - Self.reserve > file.size - before else { throw CocoaError(.fileWriteOutOfSpace) }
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
        let saved: Saved
        do { saved = try await saver.save(part, name: file.name, to: Kinds.target(for: file.name)) } catch {
            try? FileManager.default.removeItem(at: part)
            failed(file, Self.isFull(error) ? .phoneFull : .other)
            return true
        }
        try? FileManager.default.removeItem(at: part)
        troubles[file.id] = nil
        store.add(ReceivedItem(name: (file.name as NSString).lastPathComponent, size: file.size, target: saved.target, fileName: saved.fileName, detour: saved.detour), waitingFor: file.id)
        await confirm(file.id)
        return true
    }

    /// Without this the computer would offer the file again, so it is tried until it gets through.
    private func confirm(_ id: String) async {
        do { try await link.ack(id: id) } catch PCError.notFound {} catch { return }
        store.confirmed(id)
    }

    private func failed(_ file: OutboxFile, _ reason: NotReceived.Reason) {
        let tries = reason == .phoneFull ? Self.maxTries : (troubles[file.id]?.tries ?? 0) + 1 // a full phone does not change by itself
        troubles[file.id] = (file, tries, reason)
    }

    private func isOver(_ tries: Int) -> Bool { tries >= Self.maxTries }

    private func drop(_ id: String) {
        guard let file = troubles.removeValue(forKey: id)?.file else { return }
        try? FileManager.default.removeItem(at: part(of: file))
    }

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
