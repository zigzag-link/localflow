import Foundation

/// Which photos the person wants to send. By hand is not one of them: the picker takes care of that.
public enum PhotoChoice: Equatable, Sendable {
    case all
    case albums([String])
    /// This many of those that were not sent yet, newest first.
    case newest(Int)

    /// The number in what was typed, also with Arabic digits.
    public static func number(in text: String) -> Int? { nil }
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
    public var isEnough: Bool { false }

    public mutating func add(_ files: [SendItem], of photo: String, record: SentRecord) {}
}

/// What was read of a photo, for as long as the photo does not change.
public final class PhotoFiles: @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()

    public init() {}

    public func files(of photo: String, changed: Date?, read: () -> [SendItem]) -> [SendItem] { [] }
}
