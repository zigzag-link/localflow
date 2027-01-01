import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct FreePhotosTests {
    private final class Kept: @unchecked Sendable { var number = 0 }
    private let kept = Kept()
    private let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func free(_ limit: Int, used: Int = 0) -> FreePhotos { FreePhotos(file: file, limit: limit, used: used) { [kept] in kept.number = $0 } }
    private func item(_ photo: String?, _ part: Int = 1) -> SendItem { SendItem(batch: UUID(), assetID: photo, part: part) }

    @Test func aPhotoCountsOnce() {
        let free = free(10)
        free.arrived(item("a")); free.arrived(item("a", 9)) // a Live Photo is two files
        free.arrived(item("b")); free.arrived(item("b")) // sent again
        free.arrived(item(nil)); free.arrived(item(nil)) // two photos without a name
        #expect(free.left == 6 && kept.number == 4)
    }

    @Test func aNewStartGoesOnCounting() {
        free(10).arrived(item("a"))
        let again = free(10, used: kept.number)
        again.arrived(item("a")); again.arrived(item("b"))
        #expect(again.left == 8)
    }

    /// The app was deleted and installed again: its files are gone, the number is not.
    @Test func deletingTheAppGivesNoNewPhotos() {
        let free = free(10, used: 10)
        #expect(free.left == 0)
        free.arrived(item("a"))
        #expect(free.left == 0) // never below
    }

    @Test func nothingIsCountedWhilePaying() {
        let free = free(10)
        free.arrived(item("a"))
        free.setPaid(true); free.arrived(item("b"))
        free.setPaid(false)
        #expect(free.left == 9)
    }

    /// A photo counts wherever it was chosen, and nothing else does.
    @Test func otherFilesAreFree() {
        func file(_ name: String, _ size: Int64 = 1) -> SendItem {
            var item = SendItem(batch: UUID(), name: name, size: size)
            item.pick = Pick(root: UUID(), path: name)
            return item
        }
        let free = free(2)
        for name in ["a.pdf", "b.zip", "c.docx", "README", "d.mp3"] { free.arrived(file(name)) }
        #expect(free.left == 2)
        free.arrived(file("IMG_1.HEIC")); free.arrived(file("IMG_1.HEIC")) // chosen twice
        #expect(free.left == 1)
        let chosen = [file("a.pdf"), file("b.jpg"), file("c.MOV"), file("IMG_1.HEIC"), file("d.txt")]
        #expect(free.count(chosen) == 2 && free.others(chosen) == 2)
        #expect(free.part(of: chosen).map(\.name) == ["a.pdf", "b.jpg", "IMG_1.HEIC", "d.txt"])
        #expect(free.count([file("a.pdf")]) == 0)
    }

    @Test func aPartIsWholePhotos() {
        let free = free(3)
        free.arrived(item("old"))
        let chosen = [item("a"), item("a", 9), item("old"), item("b"), item("c"), item("c", 9), item("old", 9)]
        #expect(free.count(chosen) == 3)
        #expect(free.part(of: chosen).map(\.assetID) == ["a", "a", "old", "b", "old"]) // two are left, and the old one is paid for
        #expect(free.part(of: [item(nil), item(nil), item(nil)]).count == 2)
    }
}
