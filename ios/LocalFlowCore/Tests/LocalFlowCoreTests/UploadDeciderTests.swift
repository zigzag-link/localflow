import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct UploadDeciderTests {
    private func item(size: Int64 = 1000, attempts: Int = 0) -> SendItem {
        var i = SendItem(batch: UUID()); i.size = size; i.attempts = attempts; return i
    }
    private let big: Int64 = 40 * 1024 * 1024

    @Test func afterAnUpload() {
        #expect(UploadDecider.afterUpload(.saved, item: item()) == .markSent)
        #expect(UploadDecider.afterUpload(.error(.unauthorized), item: item()) == .signedOut)
        #expect(UploadDecider.afterUpload(.error(.offerNotAccepted), item: item()) == .needsNewOffer)
        #expect(UploadDecider.afterUpload(.error(.notFound), item: item()) == .needsNewOffer)
        #expect(UploadDecider.afterUpload(.error(.mismatch(canceled: true)), item: item()) == .canceledOnPC)
        #expect(UploadDecider.afterUpload(.error(.mismatch(canceled: false)), item: item()) == .askStatus(after: 0))
        #expect(UploadDecider.afterUpload(.error(.offsetMismatch(received: 5)), item: item()) == .resume(offset: 5))
        #expect(UploadDecider.afterUpload(.error(.offsetMismatch(received: 0)), item: item()) == .restart)
        #expect(UploadDecider.afterUpload(.error(.offsetMismatch(received: .max)), item: item()) == .restart) // more than the file has
        #expect(UploadDecider.afterUpload(.error(.unreachable), item: item()) == .askStatus(after: 1))
        #expect(UploadDecider.afterUpload(.error(.unreachable), item: item(attempts: 3)) == .askStatus(after: 4))
        #expect(UploadDecider.afterUpload(.error(.http(500)), item: item(attempts: 6)) == .askStatus(after: 5))
        #expect(UploadDecider.afterUpload(.error(.http(418)), item: item()) == .fail(.http(418)))
    }

    /// A row that a dead connection holds refuses for as long as it is held: waiting has to end.
    @Test func refusalsInARowEndInTheReceipt() {
        #expect(UploadDecider.afterUpload(.error(.mismatch(canceled: false)), item: item(attempts: 3)) == .askStatus(after: 3))
        #expect(UploadDecider.afterUpload(.error(.mismatch(canceled: false)), item: item(attempts: 8)) == .leaveAmbiguous)
    }

    @Test func eightFailuresGiveUp() { #expect(UploadDecider.afterUpload(.error(.unreachable), item: item(attempts: 8)) == .giveUp) }

    @Test func afterTheStatus() {
        #expect(UploadDecider.afterStatus(UploadStatus(received: 0, canceled: true, done: nil), item: item()) == .canceledOnPC)
        #expect(UploadDecider.afterStatus(UploadStatus(received: 0, canceled: false, done: true), item: item()) == .markSent)
        #expect(UploadDecider.afterStatus(UploadStatus(received: 500, canceled: false, done: nil), item: item(size: big)) == .resume(offset: 500))
        #expect(UploadDecider.afterStatus(UploadStatus(received: .max, canceled: false, done: nil), item: item(size: big)) == .restart)
        #expect(UploadDecider.afterStatus(UploadStatus(received: 500, canceled: false, done: nil), item: item()) == .restart) // small: not worth a second file
        #expect(UploadDecider.afterStatus(UploadStatus(received: 0, canceled: false, done: nil), item: item(size: big)) == .restart)
    }

    /// On 1.5.1 a saved row and a row held by a dead connection give the same 400.
    @Test func aRefusedProbeIsNeverCountedAsSent() {
        #expect(UploadDecider.afterProbe(.error(.mismatch(canceled: false)), item: item()) == .leaveAmbiguous)
        #expect(UploadDecider.afterProbe(.saved, item: item()) == .markSent)
        #expect(UploadDecider.afterProbe(.error(.unreachable), item: item()) == .askStatus(after: 1))
        #expect(UploadDecider.afterProbe(.error(.mismatch(canceled: true)), item: item()) == .canceledOnPC)
    }
}
