import Foundation

/// One thing that happened in a test. Kept on disk: iOS may end the app in the middle of a lock test.
struct LabEvent: Codable, Sendable {
    var test: String
    var kind: String // offer, queued, done, background, active, locked, woken, expired, note
    var n: Int?
    var status: Int?
    var text: String?
    var at = Date()
}

final class LabLog: @unchecked Sendable { // everything goes through `lock`
    static let shared = LabLog()
    private let lock = NSLock()
    private let file = SharedPaths.container.appending(path: "lab-events.jsonl")

    func add(_ event: LabEvent) {
        lock.withLock {
            guard var line = try? JSONEncoder().encode(event) else { return }
            line.append(10)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }
    }

    func all() -> [LabEvent] {
        let data = lock.withLock { (try? Data(contentsOf: file)) ?? Data() }
        return data.split(separator: 10).compactMap { try? JSONDecoder().decode(LabEvent.self, from: $0) }
    }

    /// Only the last run of a test counts.
    func events(of test: String) -> [LabEvent] {
        let events = all()
        guard let start = events.lastIndex(where: { $0.test == test && $0.kind == "offer" }) else { return [] }
        let end = events[(start + 1)...].firstIndex { $0.kind == "offer" } ?? events.endIndex
        return events[start..<end].filter { $0.test == test || $0.test == "app" }
    }

    func clear() { lock.withLock { try? FileManager.default.removeItem(at: file) } }
}
