import Foundation

/// How fast a send goes and how long it still takes, from the last seconds.
public struct SendRate: Sendable {
    private static let window = 10.0
    /// Sooner than this a number would only jump about.
    private static let least = 2.0
    private var samples: [(at: Date, bytes: Int64)] = []

    public init() {}

    public mutating func add(_ bytes: Int64, at now: Date = Date()) {
        if let last = samples.last, bytes < last.bytes { samples = [] } // a file started over, or another send
        samples.append((now, bytes))
        while samples.count > 2, now.timeIntervalSince(samples[1].at) >= Self.window { samples.removeFirst() }
    }

    public mutating func reset() { samples = [] }

    /// nil while there is too little to go by, and when nothing moves.
    public var bytesPerSecond: Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let time = last.at.timeIntervalSince(first.at)
        guard time >= Self.least, last.bytes > first.bytes else { return nil }
        return Double(last.bytes - first.bytes) / time
    }

    public func secondsLeft(of total: Int64) -> Double? {
        guard let speed = bytesPerSecond, let sent = samples.last?.bytes, total > sent else { return nil }
        return Double(total - sent) / speed
    }
}
