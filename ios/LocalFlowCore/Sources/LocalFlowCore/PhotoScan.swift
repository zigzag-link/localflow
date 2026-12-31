import Foundation

/// Which photos the person wants to send. By hand is not one of them: the picker takes care of that.
public enum PhotoChoice: Equatable, Sendable {
    case all
    case albums([String])
    /// This many of those that were not sent yet, newest first.
    case newest(Int)

    /// The number in what was typed, also with Arabic digits.
    public static func number(in text: String) -> Int? {
        let typed = text.trimmingCharacters(in: .whitespaces).filter { !",٬".contains($0) }
        let digits = typed.compactMap(\.wholeNumberValue).filter { $0 < 10 }
        guard digits.count == typed.count, (1...7).contains(digits.count) else { return nil }
        let number = digits.reduce(0) { $0 * 10 + $1 }
        return number > 0 ? number : nil
    }
}

/// What a look at the photo library found.
public struct PhotoScan: Sendable {
    public let choice: PhotoChoice
    public var all: [SendItem] = []
    public var notSent: [SendItem] = []
    /// How many were looked at.
    public var photos = 0
    public var photosNotSent = 0
    /// Photos without any file that could be sent. They are never counted as sent.
    public var unreadable = 0
    /// The person allowed only some photos: the rest cannot even be counted.
    public var isLimited = false
    /// The first photos that were not sent yet, to show.
    public var newest: [String] = []

    public init(_ choice: PhotoChoice) { self.choice = choice }

    /// Nothing more has to be looked at.
    public var isEnough: Bool { if case .newest(let count) = choice { photosNotSent >= count } else { false } }

    public mutating func add(_ files: [SendItem], of photo: String, record: SentRecord) {
        photos += 1
        if files.isEmpty { unreadable += 1 }
        all += files
        let new = files.filter { $0.key.map(record.contains) != true }
        guard !new.isEmpty else { return }
        notSent += new
        photosNotSent += 1
        if newest.count < 5 { newest.append(photo) }
    }
}

/// What was read of a photo, for as long as the photo does not change.
public final class PhotoFiles: @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()
    private var kept: [String: (changed: Date, files: [SendItem])] = [:]

    public init() {}

    public func files(of photo: String, changed: Date?, read: () -> [SendItem]) -> [SendItem] {
        if let changed, let known = lock.withLock({ kept[photo] }), known.changed == changed { return known.files }
        let files = read()
        if let changed, !files.isEmpty { lock.withLock { kept[photo] = (changed, files) } }
        return files
    }
}
