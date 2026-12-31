#if os(macOS)
import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct UploadContract {
    let files = TestFiles()

    private func accepting() async throws -> (PC, PCClient) {
        let pc = try await PC.start()
        try await pc.command("offers", "\"answer\":true")
        return (pc, try await pc.pairedClient().client)
    }

    private func accepted(_ client: PCClient, _ list: [OfferFile]) async throws -> String {
        let offer = try await client.offer(list)
        for _ in 0..<100 {
            if try await client.offerState(id: offer.id) == .accepted { return offer.id }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw PC.Failed(message: "not accepted")
    }

    @Test func offerWaitsThenIsAccepted() async throws {
        let pc = try await PC.start()
        let client = try await pc.pairedClient().client
        let offer = try await client.offer([OfferFile(name: "a", size: 1)])
        #expect(offer.state == .pending)
        #expect(try await client.offerState(id: offer.id) == .pending)
        try await pc.command("offers", "\"answer\":true")
        #expect(try await client.offerState(id: offer.id) == .accepted)
    }

    @Test func autoAcceptIsImmediate() async throws {
        let pc = try await PC.start()
        try await pc.command("autoAccept", "\"on\":true")
        #expect(try await pc.pairedClient().client.offer([OfferFile(name: "a", size: 1)]).state == .accepted)
    }

    @Test func declinedAndUnknownOffers() async throws {
        let pc = try await PC.start()
        try await pc.command("offers", "\"answer\":false")
        let client = try await pc.pairedClient().client
        let offer = try await client.offer([OfferFile(name: "a", size: 1)])
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await client.offerState(id: offer.id) == .denied)
        await #expect(throws: PCError.notFound) { try await client.offerState(id: "nope") }
        await #expect(throws: PCError.notFound) { try await client.cancelOffer(id: "nope") }
    }

    @Test func diskFull() async throws {
        let (pc, client) = try await accepting()
        defer { withExtendedLifetime(pc) {} } // the harness ends with it
        await #expect(throws: PCError.noSpace) { try await client.offer([OfferFile(name: "a", size: 1 << 60)]) }
    }

    @Test func uploadSavesExactBytes() async throws {
        let (pc, client) = try await accepting()
        let made = try [("zero.bin", 0), ("one.bin", 1), ("five.bin", 5_000_000)].map { try files.make($0.0, bytes: $0.1) }
        let offer = try await accepted(client, [OfferFile(name: "zero.bin", size: 0), OfferFile(name: "one.bin", size: 1), OfferFile(name: "five.bin", size: 5_000_000)])
        for (row, file) in made.enumerated() {
            #expect(try await client.upload(offer: offer, name: file.lastPathComponent, row: row, offset: 0, bodyFile: file, progress: nil) == file.lastPathComponent)
        }
        let saved = try await pc.command("list").files ?? []
        #expect(Set(saved.map(\.sha256)) == Set(try made.map(TestFiles.sha)))
    }

    @Test func refusals() async throws {
        let pc = try await PC.start()
        let client = try await pc.pairedClient().client
        let file = try files.make("a", bytes: 9)
        let waiting = try await client.offer([OfferFile(name: "a", size: 10)])
        await #expect(throws: PCError.offerNotAccepted) { try await client.upload(offer: waiting.id, name: "a", row: 0, offset: 0, bodyFile: file, progress: nil) }
        try await pc.command("offers", "\"answer\":true")
        await #expect(throws: PCError.mismatch(canceled: false)) { try await client.upload(offer: waiting.id, name: "a", row: 0, offset: 0, bodyFile: file, progress: nil) }
    }

    @Test func resumeFromPart() async throws {
        let (pc, client) = try await accepting()
        let file = try files.make("big.bin", bytes: 5_000_000)
        let offer = try await accepted(client, [OfferFile(name: "big.bin", size: 5_000_000)])
        try RawUpload(client.uploadRequest(offer: offer, name: "big.bin", row: 0, offset: 0), file: file, bytes: 2_000_000).cut()
        let received = try await partial(client, offer, "big.bin")
        #expect((1...2_000_000).contains(received))
        await #expect(throws: PCError.offsetMismatch(received: received)) {
            try await client.upload(offer: offer, name: "big.bin", row: 0, offset: received - 1, bodyFile: tail(file, from: received - 1), progress: nil)
        }
        _ = try await client.upload(offer: offer, name: "big.bin", row: 0, offset: received, bodyFile: tail(file, from: received), progress: nil)
        #expect(try await pc.command("list").files?.map(\.sha256) == [try TestFiles.sha(file)])
    }

    @Test func restartFromZeroOverwrites() async throws {
        let (pc, client) = try await accepting()
        let file = try files.make("big.bin", bytes: 3_000_000)
        let offer = try await accepted(client, [OfferFile(name: "big.bin", size: 3_000_000)])
        try RawUpload(client.uploadRequest(offer: offer, name: "big.bin", row: 0, offset: 0), file: file, bytes: 1_000_000).cut()
        _ = try await partial(client, offer, "big.bin")
        _ = try await client.upload(offer: offer, name: "big.bin", row: 0, offset: 0, bodyFile: file, progress: nil)
        #expect(try await pc.command("list").files?.map(\.sha256) == [try TestFiles.sha(file)])
    }

    @Test func secondUploadOfASavedRow() async throws {
        let (pc, client) = try await accepting()
        let file = try files.make("a", bytes: 10)
        let offer = try await accepted(client, [OfferFile(name: "a", size: 10)])
        _ = try await client.upload(offer: offer, name: "a", row: 0, offset: 0, bodyFile: file, progress: nil)
        await #expect(throws: PCError.mismatch(canceled: false)) { try await client.upload(offer: offer, name: "a", row: 0, offset: 0, bodyFile: file, progress: nil) }
        let status = try await client.uploadStatus(offer: offer, name: "a")
        #expect(status.received == 0 && !status.canceled)
        #expect(try await pc.command("list").files?.count == 1)
    }

    @Test func stopReportsSavedRows() async throws {
        let (pc, client) = try await accepting()
        defer { withExtendedLifetime(pc) {} } // the harness ends with it
        let file = try files.make("a", bytes: 10)
        let offer = try await accepted(client, (0..<4).map { OfferFile(name: "f\($0)", size: 10) })
        for row in [0, 2] { _ = try await client.upload(offer: offer, name: "f\(row)", row: row, offset: 0, bodyFile: file, progress: nil) }
        #expect(try await client.cancelOffer(id: offer).sorted() == [0, 2])
        await #expect(throws: PCError.offerNotAccepted) { try await client.upload(offer: offer, name: "f1", row: 1, offset: 0, bodyFile: file, progress: nil) }
    }

    @Test func twinNames() async throws {
        let (pc, client) = try await accepting()
        let twins = [try files.make("1", bytes: 10), try files.make("2", bytes: 10)]
        let offer = try await accepted(client, [OfferFile(name: "a.jpg", size: 10), OfferFile(name: "a.jpg", size: 10)])
        for row in 0..<2 { _ = try await client.upload(offer: offer, name: "a.jpg", row: row, offset: 0, bodyFile: twins[row], progress: nil) }
        #expect(try await pc.command("list").files?.map(\.name).sorted() == ["a (1).jpg", "a.jpg"])
    }

    @Test func oddNames() async throws {
        let (pc, client) = try await accepting()
        let names = ["صورة ١.jpg", "😀.png", "a:b?.txt", String(repeating: "n", count: 200) + ".jpg", "x/y.txt", "a+b & c=d.txt"]
        let file = try files.make("a", bytes: 10)
        let offer = try await accepted(client, names.map { OfferFile(name: $0, size: 10) })
        for (row, name) in names.enumerated() {
            #expect(try await !client.upload(offer: offer, name: name, row: row, offset: 0, bodyFile: file, progress: nil).isEmpty)
        }
        let saved = try await pc.command("list").files ?? []
        #expect(saved.count == names.count)
        #expect(Set(saved.map(\.sha256)) == [try TestFiles.sha(file)])
    }

    /// The PC needs a moment to notice the cut.
    private func partial(_ client: PCClient, _ offer: String, _ name: String) async throws -> Int64 {
        var last: Int64 = -1
        for _ in 0..<100 {
            let now = try await client.uploadStatus(offer: offer, name: name).received
            if now > 0, now == last { return now }
            last = now
            try await Task.sleep(for: .milliseconds(50))
        }
        return last
    }

    private func tail(_ file: URL, from offset: Int64) throws -> URL {
        let url = files.folder.appending(path: UUID().uuidString)
        try Data(contentsOf: file).dropFirst(Int(offset)).write(to: url)
        return url
    }
}
#endif
