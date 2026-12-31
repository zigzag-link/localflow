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
    }

    @Test func whatReloadMakesOfEachState() throws {
        let first = try ledger()
        try Data([1]).write(to: folder.appending(path: "here"))
        func item(_ state: FileState, file: String? = nil, offer: String? = nil) -> SendItem {
            var i = SendItem(batch: UUID())
            i.state = state; i.localFile = file; i.offerID = offer; i.row = offer == nil ? nil : 0
            return i
        }
        first.add([item(.picked), item(.preparing), item(.prepared, file: "here"), item(.prepared, file: "gone"), item(.offered, file: "here", offer: "o"),
                   item(.uploading, file: "here", offer: "o"), item(.ambiguous, file: "here", offer: "o"), item(.sent), item(.failed)])
        try first.save()
        #expect(try ledger().items.map(\.state) == [.needsReselect, .needsReselect, .prepared, .needsReselect, .ambiguous, .ambiguous, .ambiguous, .sent, .failed])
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
}
