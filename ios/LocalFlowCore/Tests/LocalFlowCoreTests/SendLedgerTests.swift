import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct SendLedgerTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ledger-\(UUID().uuidString)")
    private func ledger() throws -> SendLedger {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return SendLedger(file: folder.appending(path: "ledger.json"), preparedFolder: folder)
    }

    @Test func survivesReload() throws {
        let first = try ledger()
        var item = SendItem(batch: UUID(), assetID: "A/L0/001")
        item.state = .sent
        first.add([item])
        try first.save()
        #expect(try ledger().items == [item])
        #expect(try ledger().count(.sent) == 1)
    }

    @Test func whatReloadMakesOfEachState() throws {
        let first = try ledger()
        try Data([1]).write(to: folder.appending(path: "here"))
        func item(_ state: FileState, file: String? = nil, offer: String? = nil) -> SendItem {
            var i = SendItem(batch: UUID())
            i.state = state; i.localFile = file; i.offerID = offer; i.row = offer == nil ? nil : 0
            return i
        }
        var fromLibrary = item(.picked), offeredFromLibrary = item(.offered, offer: "o")
        fromLibrary.part = 1
        offeredFromLibrary.part = 1
        first.add([item(.picked), fromLibrary, offeredFromLibrary, item(.prepared, file: "here"), item(.prepared, file: "gone"), item(.offered, file: "here", offer: "o"),
                   item(.uploading, file: "here", offer: "o"), item(.ambiguous, file: "here", offer: "o"), item(.sent), item(.failed)])
        try first.save()
        #expect(try ledger().items.map(\.state) == [.needsReselect, .picked, .ambiguous, .prepared, .needsReselect, .ambiguous, .ambiguous, .ambiguous, .sent, .failed])
    }

    @Test func damagedFileStartsEmpty() throws {
        _ = try ledger()
        try Data("[".utf8).write(to: folder.appending(path: "ledger.json"))
        #expect(try ledger().items.isEmpty)
    }

    @Test func updateFindsTheItem() throws {
        let l = try ledger()
        let items = (0..<5).map { _ in SendItem(batch: UUID()) }
        l.add(items)
        l.update(items[3].id) { $0.state = .failed }
        #expect(l.items.map(\.state) == [.picked, .picked, .picked, .failed, .picked])
        l.remove { $0.state == .failed }
        l.update(items[4].id) { $0.state = .sent } // positions moved
        #expect(l.items.map(\.state) == [.picked, .picked, .picked, .sent])
    }

    /// The counts have to agree with a plain look at every item, whatever happened before.
    @Test func countsStayRight() throws {
        let l = try ledger()
        l.add((0..<60).map { SendItem(batch: UUID(), name: "f\($0)", size: $0 % 3 == 0 ? nil : Int64($0)) })
        let states: [FileState] = [.picked, .prepared, .offered, .uploading, .ambiguous, .sent, .failed, .canceled, .needsReselect]
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            l.update(l.items.randomElement(using: &random)!.id) {
                $0.state = states.randomElement(using: &random)!
                $0.localFile = Bool.random() ? "x" : nil
                $0.isLate = Bool.random()
            }
        }
        for kind in SendLedger.Kind.allCases {
            let right = l.items.filter(kind.holds)
            #expect(l.count(kind) == right.count, "\(kind)")
            #expect(l.first(kind) == right.first, "\(kind)")
            #expect(l.first(kind, except: Set(right.prefix(1).map(\.id))) == right.dropFirst().first, "\(kind)")
            #expect(l.all(kind, limit: 5) == Array(right.prefix(5)), "\(kind)")
        }
        #expect(l.bytesSent == l.items.filter { $0.state == .sent }.reduce(0) { $0 + ($1.size ?? 0) })
        #expect(l.bytesTotal == l.items.filter { $0.state != .canceled }.reduce(0) { $0 + ($1.size ?? 0) })
    }

    @Test func theRecordOfSentFilesGrows() throws {
        _ = try ledger()
        let file = folder.appending(path: "sent.txt")
        let first = SentRecord(file: file)
        #expect(!first.contains("a#1"))
        first.insert("a#1"); first.insert("b#1"); first.insert("a#1")
        let again = SentRecord(file: file)
        #expect(again.count == 2 && again.contains("b#1") && !again.contains("a"))
    }
}
