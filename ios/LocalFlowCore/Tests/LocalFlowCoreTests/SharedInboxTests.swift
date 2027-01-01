import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct SharedInboxTests {
    private let files = TestFiles()
    private var folder: URL { files.folder.appending(path: "inbox") }
    private var inbox: SharedInbox { SharedInbox(folder: folder) }
    private var names: [String] { inbox.entries().map(\.file.lastPathComponent) }

    /// As the app lists them.
    private func items() -> [SendItem] {
        let picked = PickedFiles(file: files.folder.appending(path: "picked.json"))
        return inbox.entries().flatMap { entry in picked.add([entry.file]).map { var item = $0; item.shared = entry.id; return item } }
    }

    private func share(_ file: URL, name: String, isTemporary: Bool) throws { inbox.show([try inbox.add(file, name: name, isTemporary: isTemporary)]) }

    /// The app must not send what was canceled in the share sheet, nor the first half of it.
    @Test func nothingShowsBeforeTheEndAndWhatIsCanceledIsGone() throws {
        let ids = try ["a.pdf", "b.pdf", "c.pdf"].map { try inbox.add(files.make($0, bytes: 10), name: $0, isTemporary: true) }
        #expect(names.isEmpty)
        inbox.discard(ids[1])
        inbox.show(ids)
        #expect(names == ["a.pdf", "c.pdf"])
        inbox.discard(ids[0])
        #expect(names == ["c.pdf"])
    }

    @Test func theyComeInOrderAndTheOriginalStays() throws {
        #expect(names.isEmpty)
        let original = try files.make("b.pdf", bytes: 10)
        try share(original, name: "b.pdf", isTemporary: false)
        try share(files.make("tmp/x", bytes: 20), name: "a.jpg", isTemporary: true)
        try share(original, name: "b.pdf", isTemporary: false) // the same name twice
        #expect(names == ["b.pdf", "a.jpg", "b.pdf"])
        #expect(FileManager.default.fileExists(atPath: original.path))
        #expect(!FileManager.default.fileExists(atPath: files.folder.appending(path: "tmp/x").path))
    }

    @Test func whatArrivedIsDeleted() throws {
        try share(files.make("a.pdf", bytes: 10), name: "a.pdf", isTemporary: true)
        for name in ["Trip/1.txt", "Trip/day/2.txt"] { _ = try files.make(name, bytes: 5) }
        try share(files.folder.appending(path: "Trip"), name: "Trip", isTemporary: false)
        let all = items()
        #expect(all.map(\.place) == ["a.pdf", "Trip/1.txt", "Trip/day/2.txt"])
        inbox.remove(all[0]); inbox.remove(all[1])
        #expect(items().map(\.place) == ["Trip/day/2.txt"])
        inbox.remove(all[2])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(FileManager.default.fileExists(atPath: files.folder.appending(path: "Trip/1.txt").path)) // the person's own
    }

    /// A slash typed into a name is a colon on the disk, and the computer gets a dash.
    @Test func aFolderWithAnotherNameOnTheDiskIsDeletedToo() throws {
        _ = try files.make("1:2/a.txt", bytes: 5)
        try share(files.folder.appending(path: "1:2"), name: "1:2", isTemporary: false)
        let item = try #require(items().first)
        #expect(!item.place.contains(":") && item.place.hasSuffix("/a.txt"))
        inbox.remove(item)
        #expect(names.isEmpty)
    }

    @Test func aHalfCopyIsNotShown() throws {
        let half = folder.appending(path: String(format: ".%017.0f-x", Date().timeIntervalSince1970 * 1_000_000))
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        try Data(count: 5).write(to: half.appending(path: "a.pdf"))
        #expect(names.isEmpty && FileManager.default.fileExists(atPath: half.path))
        #expect(inbox.entries(now: Date() + 100_000).isEmpty && !FileManager.default.fileExists(atPath: half.path))
    }

    @Test func itemsWithoutACopyAreLeftAlone() throws {
        try share(files.make("a.pdf", bytes: 10), name: "a.pdf", isTemporary: true)
        inbox.remove(SendItem(batch: UUID(), name: "a.pdf"))
        #expect(names == ["a.pdf"])
    }
}
