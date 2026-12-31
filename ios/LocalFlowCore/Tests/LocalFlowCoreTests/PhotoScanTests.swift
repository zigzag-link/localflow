import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct PhotoScanTests {
    private func record(_ sent: String...) -> SentRecord {
        let record = SentRecord(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        sent.forEach(record.insert)
        return record
    }

    private func file(_ key: String) -> SendItem { SendItem(batch: UUID(), assetID: String(key.prefix(1)), part: 1, key: key, name: key) }

    @Test func countsWhatWasNotSent() {
        var scan = PhotoScan(.all)
        let sent = record("a#1", "b#1")
        scan.add([file("a#1")], of: "a", record: sent)
        scan.add([file("b#1"), file("b#9")], of: "b", record: sent) // its video did not arrive
        scan.add([file("c#1")], of: "c", record: sent)
        scan.add([], of: "d", record: sent)
        #expect(scan.photos == 4 && scan.photosNotSent == 2 && scan.unreadable == 1)
        #expect(scan.all.compactMap(\.key) == ["a#1", "b#1", "b#9", "c#1"])
        #expect(scan.notSent.compactMap(\.key) == ["b#9", "c#1"])
        #expect(scan.newest == ["b", "c"])
        #expect(!scan.isEnough)
    }

    /// 1000 means 1000 more photos, not the 1000 newest ones that may all have been sent.
    @Test func aNumberCountsPhotosNotSentYet() {
        var scan = PhotoScan(.newest(2))
        let sent = record("a#1", "b#1")
        for id in ["a", "b", "c"] { scan.add([file("\(id)#1")], of: id, record: sent) }
        #expect(!scan.isEnough)
        scan.add([file("d#1"), file("d#9")], of: "d", record: sent) // one photo, two files
        #expect(scan.isEnough)
        #expect(scan.photosNotSent == 2 && scan.notSent.count == 3)
    }

    @Test func showsFiveAtMost() {
        var scan = PhotoScan(.albums(["x"]))
        for n in 0..<9 { scan.add([file("\(n)#1")], of: "\(n)", record: record()) }
        #expect(scan.newest == ["0", "1", "2", "3", "4"])
    }

    @Test(arguments: [("1000", 1000), (" 250 ", 250), ("١٢٠٠", 1200), ("۵۰", 50), ("1,500", 1500), ("١٬٥٠٠", 1500), ("0", nil), ("", nil), ("abc", nil), ("-5", nil), ("12a", nil), ("99999999999999999999", nil)] as [(String, Int?)])
    func numbersAsTyped(_ text: String, _ number: Int?) { #expect(PhotoChoice.number(in: text) == number) }

    /// 33,000 photos are read once. An edited one is read again.
    @Test func aPhotoIsReadAgainOnlyWhenItChanged() {
        let kept = PhotoFiles()
        let day = Date(timeIntervalSince1970: 1000)
        var reads = 0
        func look(_ changed: Date?, _ files: [SendItem]) -> [String?] { kept.files(of: "a", changed: changed) { reads += 1; return files }.map(\.key) }
        #expect(look(day, [file("a#1")]) == ["a#1"])
        #expect(look(day, []) == ["a#1"] && reads == 1)
        #expect(look(day + 1, [file("a#1"), file("a#5")]) == ["a#1", "a#5"] && reads == 2)
        #expect(look(nil, [file("a#1")]) == ["a#1"] && reads == 3) // no date: nothing to go by
        #expect(look(nil, []) == [] && reads == 4)
    }

    /// Nothing found may only mean that the library was not ready.
    @Test func nothingFoundIsNotKept() {
        let kept = PhotoFiles()
        var reads = 0
        for _ in 0..<2 { _ = kept.files(of: "a", changed: Date(timeIntervalSince1970: 1)) { reads += 1; return [] } }
        #expect(reads == 2)
    }
}
