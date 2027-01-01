import CryptoKit
import Foundation
@testable import LocalFlowCore

/// Files with random contents in a folder of their own.
struct TestFiles {
    let folder = FileManager.default.temporaryDirectory.appending(path: "send-\(UUID().uuidString)")

    func make(_ name: String, bytes: Int) throws -> URL {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: bytes)
        if bytes > 0 { data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) } }
        try data.write(to: url)
        return url
    }

    static func sha(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }
}

struct NotScripted: Error {}

/// So that a stand-in for the PC only has to say what its test needs.
extension PCLink {
    func hello() async throws -> Hello { throw NotScripted() }
    func requestPairing(code: String, name: String) async throws -> String { throw NotScripted() }
    func pairingStatus(requestID: String) async throws -> PairStatus { throw NotScripted() }
    func me() async throws -> String { throw NotScripted() }
    func offer(_ files: [OfferFile]) async throws -> Offer { throw NotScripted() }
    func offerState(id: String) async throws -> OfferState { throw NotScripted() }
    func cancelOffer(id: String) async throws -> [Int] { throw NotScripted() }
    func uploadStatus(offer: String, name: String) async throws -> UploadStatus { throw NotScripted() }
    func upload(offer: String, name: String, row: Int, offset: Int64, bodyFile: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String { throw NotScripted() }
    func outbox() async throws -> [OutboxFile] { throw NotScripted() }
    func download(_ item: OutboxFile, to file: URL, progress: (@Sendable (Int64) -> Void)?) async throws { throw NotScripted() }
    func ack(id: String) async throws { throw NotScripted() }
}
