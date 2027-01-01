import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct PickedFilesTests {
    private let files = TestFiles()
    private var store: URL { files.folder.appending(path: "picked.json") }

    private func copies() throws -> URL {
        let folder = files.folder.appending(path: "prepared")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aFileKeepsItsNameAndSize() throws {
        let items = PickedFiles(file: store).add([try files.make("archive.tar.gz", bytes: 30), try files.make("README", bytes: 0)])
        #expect(items.map(\.name) == ["archive.tar.gz", "README"])
        #expect(items.map(\.size) == [30, 0])
        #expect(items.map(\.place) == ["archive.tar.gz", "README"])
    }

    @Test func aFolderKeepsItsPlacesAndHiddenFilesStay() throws {
        for name in ["Trip/a.txt", "Trip/day 1/صورة.jpg", "Trip/day 1/deep/c d.pdf", "Trip/.DS_Store", "Trip/.git/config"] { _ = try files.make(name, bytes: 5) }
        try FileManager.default.createDirectory(at: files.folder.appending(path: "Trip/empty"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: files.folder.appending(path: "Trip/loop"), withDestinationURL: files.folder.appending(path: "Trip"))
        let items = PickedFiles(file: store).add([files.folder.appending(path: "Trip")])
        #expect(Set(items.map(\.place)) == ["Trip/a.txt", "Trip/day 1/صورة.jpg", "Trip/day 1/deep/c d.pdf"])
        #expect(items.allSatisfy { $0.size == 5 })
    }

    @Test func anEmptyFolderIsNothing() throws {
        let folder = files.folder.appending(path: "empty")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(PickedFiles(file: store).add([folder]).isEmpty)
    }

    /// iCloud Drive leaves a hidden stand-in for a file that is not on the phone.
    @Test func aFileOnlyInICloudIsNotForgotten() throws {
        _ = try files.make("Trip/.plan.pdf.icloud", bytes: 5)
        let items = PickedFiles(file: store).add([files.folder.appending(path: "Trip")])
        #expect(items.map(\.place) == ["Trip/plan.pdf"] && items.first?.size == nil)
    }

    /// An é can be one letter or two, and the computer should get the usual one.
    @Test func namesAreComposed() throws {
        let items = PickedFiles(file: store).add([try files.make("cafe\u{301}/re\u{301}sume\u{301}.txt", bytes: 5).deletingLastPathComponent()])
        #expect(items.first?.place.utf8.elementsEqual("caf\u{e9}/r\u{e9}sum\u{e9}.txt".utf8) == true)
    }

    @Test func itIsCopiedAlsoAfterARelaunch() async throws {
        let original = try files.make("Trip/a.txt", bytes: 500)
        let item = try #require(PickedFiles(file: store).add([files.folder.appending(path: "Trip")]).first)
        let copy = try await PickedFiles(file: store).prepare(item, into: copies(), mayDownload: false)
        #expect(try TestFiles.sha(copy.file) == TestFiles.sha(original))
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func whatIsGoneFails() async throws {
        let original = try files.make("Trip/a.txt", bytes: 5), picked = PickedFiles(file: store)
        let item = try #require(picked.add([files.folder.appending(path: "Trip")]).first)
        try FileManager.default.removeItem(at: original)
        await #expect(throws: (any Error).self) { try await picked.prepare(item, into: copies(), mayDownload: true) }
        picked.clear()
        await #expect(throws: PickedFiles.Failure.gone) { try await PickedFiles(file: store).prepare(item, into: copies(), mayDownload: true) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: copies().path).isEmpty)
    }

    @Test func eachChoiceHasItsOwnFilesAndCanBeForgotten() async throws {
        for name in ["Trip/a.txt", "Trip/b.txt", "c.txt"] { _ = try files.make(name, bytes: 5) }
        try FileManager.default.createDirectory(at: files.folder.appending(path: "empty"), withIntermediateDirectories: true)
        let picked = PickedFiles(file: store)
        let each = picked.each(["Trip", "empty", "c.txt"].map { files.folder.appending(path: $0) })
        #expect(each.map { $0.map(\.place) } == [["Trip/a.txt", "Trip/b.txt"], [], ["c.txt"]])
        picked.forget(each[0])
        for source in [picked, PickedFiles(file: store)] {
            await #expect(throws: PickedFiles.Failure.gone) { try await source.prepare(each[0][0], into: copies(), mayDownload: true) }
            _ = try await source.prepare(each[2][0], into: copies(), mayDownload: true)
        }
    }

    /// A copy goes on after a stop, so two of them can run for one file.
    @Test func copiesOfOneFileDoNotDisturbEachOther() async throws {
        let original = try files.make("film.mov", bytes: 3_000_000), picked = PickedFiles(file: store), folder = try copies()
        let item = try #require(picked.add([original]).first)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<6 { group.addTask { _ = try? await picked.prepare(item, into: folder, mayDownload: true) } }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [item.id.uuidString])
        #expect(try TestFiles.sha(folder.appending(path: item.id.uuidString)) == TestFiles.sha(original))
    }

    /// The ledger of an earlier version knows nothing of these.
    @Test func anOlderLedgerIsRead() throws {
        let old = #"[{"id":"6F1C5B0A-0B0A-4F7B-9D55-0A5B7C1D2E3F","batch":"6F1C5B0A-0B0A-4F7B-9D55-0A5B7C1D2E3F","assetID":"a","part":1,"name":"a.jpg","isLate":false,"state":"picked","attempts":0,"rounds":0}]"#
        let items = try JSONDecoder().decode([SendItem].self, from: Data(old.utf8))
        #expect(items.first?.pick == nil && items.first?.place == "a.jpg")
    }
}

#if os(macOS)
/// Files and folders through the PC's real server.
@Suite struct PickedFilesContract {
    private let files = TestFiles()

    @Test(.timeLimit(.minutes(2))) func foldersArriveAsTheyAre() async throws {
        let pc = try await PC.start()
        try await pc.command("offers", "\"answer\":true")
        let phone = try await pc.pairedClient()
        let names = ["Trip/a.txt", "Trip/empty.txt", "Trip/day 1/صورة المكتب.jpg", "Trip/day 1/50% + tax & #2?.pdf", "Trip/day 2/a.txt", "Work/a.txt", "a.txt", "other/a.txt"]
        for (i, name) in names.enumerated() { _ = try files.make(name, bytes: name.contains("empty") ? 0 : 1000 + i) }
        let picked = PickedFiles(file: files.folder.appending(path: "picked.json"))
        let engine = try SendEngine(link: phone.client, folder: files.folder.appending(path: "engine"), library: picked)
        // two files of one name from different places, and two folders
        await engine.start(picked.add(["Trip", "Work", "a.txt", "other/a.txt"].map { files.folder.appending(path: $0) }), source: nil)
        for _ in 0..<1200 where await engine.snapshot().phase != .finished { try await Task.sleep(for: .milliseconds(50)) }
        let end = await engine.snapshot()
        #expect(end.sent == 8 && end.failed == 0)
        let saved = Dictionary(uniqueKeysWithValues: (try await pc.command("list").files ?? []).map { ($0.name, $0.sha256) })
        for name in names.prefix(7) {
            let onPC = name.replacing("?", with: "_") // Windows allows no question mark
            #expect(saved[onPC] == (try TestFiles.sha(files.folder.appending(path: name))), "\(name)")
        }
        #expect(saved["a (2).txt"] == (try TestFiles.sha(files.folder.appending(path: "other/a.txt"))))
        #expect(saved.count == 8)
        #expect(try await pc.command("prompts").count == 1)
    }
}
#endif
