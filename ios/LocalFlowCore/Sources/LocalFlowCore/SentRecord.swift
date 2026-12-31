import Foundation

/// What this computer already has, for "not sent yet". One line for each file, only ever added to.
public final class SentRecord: @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()
    private let file: URL
    private var keys: Set<String>

    public init(file: URL) {
        self.file = file
        keys = Set(((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
    }

    public var count: Int { lock.withLock { keys.count } }
    public func contains(_ key: String) -> Bool { lock.withLock { keys.contains(key) } }

    public func insert(_ key: String) {
        lock.withLock {
            guard keys.insert(key).inserted else { return }
            let line = Data((key + "\n").utf8)
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else { try? SendLedger.writeProtected(line, to: file) }
        }
    }
}
