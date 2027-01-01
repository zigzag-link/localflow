import Foundation

/// What the app asks of a computer. `PCClient` is the real one.
public protocol PCLink: Sendable {
    func hello() async throws -> Hello
    func requestPairing(code: String, name: String) async throws -> String
    func pairingStatus(requestID: String) async throws -> PairStatus
    func me() async throws -> String

    func offer(_ files: [OfferFile]) async throws -> Offer
    func offerState(id: String) async throws -> OfferState
    /// Ends the offer. Returns the rows that did arrive: the only exact receipt PC 1.5.1 gives.
    func cancelOffer(id: String) async throws -> [Int]
    func uploadStatus(offer: String, name: String) async throws -> UploadStatus
    /// `bodyFile` holds exactly the bytes to send: the whole file at offset 0, else its tail. Returns the saved name.
    func upload(offer: String, name: String, row: Int, offset: Int64, bodyFile: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String

    /// The files the computer has for this phone.
    func outbox() async throws -> [OutboxFile]
    /// Goes on after what `file` holds already, and takes at most `limit` more. The computer keeps the file on its list until `ack`.
    func download(_ item: OutboxFile, to file: URL, limit: Int64, progress: (@Sendable (Int64) -> Void)?) async throws
    /// The file is saved on this phone.
    func ack(id: String) async throws
}
