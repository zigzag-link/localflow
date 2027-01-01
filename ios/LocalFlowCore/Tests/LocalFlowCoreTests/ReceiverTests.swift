import Foundation
import Testing
@testable import LocalFlowCore

/// A computer with files for this phone.
private final class QueuePC: PCLink, @unchecked Sendable { // everything goes through `lock`
    enum Trouble { case lost(after: Int), notFound, full }
    private let lock = NSLock()
    private var files: [OutboxFile] = []
    private var bytes: [String: Data] = [:]
    private var trouble: [String: [Trouble]] = [:]
    private var isAway = false, ackFails = false
    private var slow: [String: Duration] = [:]
    private var asked: [String] = [], acks: [String] = [], offsets: [Int] = [], atOnce = 0, most = 0

    func add(_ id: String, _ name: String, _ data: Data = Data("hello".utf8), _ trouble: [Trouble] = []) {
        lock.withLock { files.append(OutboxFile(id: id, name: name, size: Int64(data.count))); bytes[id] = data; self.trouble[id] = trouble }
    }
    func set(isAway: Bool? = nil, ackFails: Bool? = nil) { lock.withLock { self.isAway = isAway ?? self.isAway; self.ackFails = ackFails ?? self.ackFails } }
    func makeSlow(_ id: String, _ time: Duration) { lock.withLock { slow[id] = time } }
    func takeOffTheList(_ id: String) { lock.withLock { files.removeAll { $0.id == id } } }
    var downloads: [String] { lock.withLock { asked } }
    var acked: [String] { lock.withLock { acks } }
    var startedAt: [Int] { lock.withLock { offsets } }
    var mostAtOnce: Int { lock.withLock { most } }

    func outbox() async throws -> [OutboxFile] { try lock.withLock { if isAway { throw PCError.unreachable }; return files } }

    func download(_ item: OutboxFile, to file: URL, progress: (@Sendable (Int64) -> Void)?) async throws {
        let have = (try? Data(contentsOf: file)) ?? Data()
        let (data, problem) = lock.withLock { () -> (Data, Trouble?) in
            asked.append(item.id); offsets.append(have.count)
            atOnce += 1; most = max(most, atOnce)
            return (bytes[item.id]!, trouble[item.id]!.isEmpty ? nil : trouble[item.id]!.removeFirst())
        }
        defer { lock.withLock { atOnce -= 1 } }
        try await Task.sleep(for: lock.withLock { slow[item.id] } ?? .milliseconds(10))
        switch problem {
        case .lost(let after): try data.prefix(max(after, have.count)).write(to: file); throw PCError.unreachable
        case .notFound: throw PCError.notFound
        case .full: throw CocoaError(.fileWriteOutOfSpace)
        case nil: try (have + data.dropFirst(have.count)).write(to: file); progress?(Int64(data.count))
        }
    }

    func ack(id: String) async throws {
        try lock.withLock {
            if ackFails { throw PCError.unreachable }
            guard files.contains(where: { $0.id == id }) else { throw PCError.notFound }
            files.removeAll { $0.id == id }
            acks.append(id)
        }
    }
}

/// Puts everything in one folder, as the Files app would.
private struct FolderSaver: FileSaver {
    let files: ReceivedFiles
    var fails = false
    /// The app dies right after the file was moved, or right before.
    var dies: Death?
    enum Death { case before, after }
    func save(_ part: URL, name: String, to target: SaveTarget, about: @escaping @Sendable (Saved) -> Void) async throws -> Saved {
        if fails { throw CocoaError(.fileWriteUnknown) }
        if dies == .before { about(Saved(target: .files, fileName: name)); try await Task.sleep(for: .seconds(600)) }
        let place = try files.take(part, name: name) { about(Saved(target: .files, fileName: $0)) }
        if dies == .after { try await Task.sleep(for: .seconds(600)) }
        return Saved(target: .files, fileName: place)
    }
    func isThere(_ saved: Saved) async -> Bool { saved.fileName.map(files.isThere) ?? false }
}

@Suite struct ReceiverTests {
    private let test = TestFiles()
    private let pc = QueuePC()
    private var documents: URL { test.folder.appending(path: "Documents") }

    private func receiver(saveFails: Bool = false, freeSpace: @escaping @Sendable () -> Int64 = { .max }) -> Receiver {
        Receiver(link: pc, saver: FolderSaver(files: ReceivedFiles(folder: documents), fails: saveFails), folder: test.folder.appending(path: "receive"), every: .milliseconds(50), freeSpace: freeSpace)
    }

    /// Waits for it, up to 10 seconds: a busy machine can take its time.
    private func until(_ isSo: () async -> Bool) async throws {
        for _ in 0..<500 { if await isSo() { return }; try await Task.sleep(for: .milliseconds(20)) }
    }

    private func read(_ name: String) -> Data? { try? Data(contentsOf: documents.appending(path: name)) }

    @Test func aFileIsSavedAndTakenOffTheList() async throws {
        pc.add("a", "report.pdf", Data("report".utf8))
        let receiver = receiver()
        await receiver.pollOnce()
        #expect(read("report.pdf") == Data("report".utf8))
        #expect(pc.acked == ["a"])
        let state = await receiver.state
        #expect(state.items.map(\.name) == ["report.pdf"])
        #expect(state.items.first?.fileName == "report.pdf")
        #expect(state.current.isEmpty && state.waiting == 0 && state.failed.isEmpty)
        let left = try FileManager.default.subpathsOfDirectory(atPath: test.folder.appending(path: "receive").path)
        #expect(!left.contains { $0.hasSuffix(".pdf") })
    }

    @Test func twoAtATimeAndEachOnce() async throws {
        for i in 0..<20 { pc.add("f\(i)", "f\(i).txt") }
        let receiver = receiver()
        async let one: Void = receiver.pollOnce()
        async let two: Void = receiver.pollOnce()
        _ = await (one, two)
        #expect(pc.downloads.count == 20 && Set(pc.downloads).count == 20)
        #expect(pc.mostAtOnce == 2)
        #expect(await receiver.state.items.count == 20)
    }

    @Test func whatCouldNotBeSavedIsNotConfirmed() async throws {
        pc.add("a", "a.txt")
        let receiver = receiver(saveFails: true)
        for _ in 0..<5 { await receiver.pollOnce() }
        #expect(pc.acked.isEmpty)
        #expect(pc.downloads.count == 3) // then it waits for the person
        #expect(await receiver.state.failed.map(\.reason) == [.other])
        await receiver.retryFailed()
        #expect(await receiver.state.failed.isEmpty)
        await receiver.pollOnce()
        #expect(pc.downloads.count == 4)
    }

    /// The app may be closed, or the Wi-Fi gone, between saving a file and telling the computer.
    @Test func aSavedFileIsNeverFetchedAgain() async throws {
        pc.add("a", "a.txt")
        pc.set(ackFails: true)
        await receiver().pollOnce()
        #expect(pc.downloads == ["a"] && pc.acked.isEmpty)
        pc.set(ackFails: false)
        let later = receiver() // after a relaunch
        #expect(await later.state.items.map(\.name) == ["a.txt"])
        await later.pollOnce()
        #expect(pc.downloads == ["a"] && pc.acked == ["a"])
        #expect(await later.state.items.count == 1)
    }

    @Test(arguments: [(FolderSaver.Death.after, 1), (.before, 2)])
    fileprivate func anAppThatDiedWhileSavingHasTheFileOnce(_ dies: FolderSaver.Death, _ downloads: Int) async throws {
        pc.add("a", "a.txt")
        let first = Receiver(link: pc, saver: FolderSaver(files: ReceivedFiles(folder: documents), dies: dies), folder: test.folder.appending(path: "receive"))
        let dying = Task { await first.pollOnce() }
        let notes = test.folder.appending(path: "receive/saving").path
        try await until { (try? FileManager.default.contentsOfDirectory(atPath: notes))?.isEmpty == false && (dies == .before || read("a.txt") != nil) }

        let second = receiver()
        await second.pollOnce()
        #expect(pc.downloads.count == downloads && pc.acked == ["a"])
        #expect(await second.state.items.map(\.name) == ["a.txt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: documents.path) == ["a.txt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: notes).isEmpty)
        dying.cancel()
    }

    /// The computer app died before it had written down that the file is here.
    @Test func aComputerThatForgotTheReceiptGetsItAgain() async throws {
        pc.add("a", "a.txt")
        let receiver = receiver()
        await receiver.pollOnce()
        pc.add("a", "a.txt")
        await self.receiver().pollOnce() // also after a relaunch
        #expect(pc.downloads == ["a"] && pc.acked == ["a", "a"])
        #expect(await self.receiver().state.items.count == 1)
    }

    @Test func aCutDownloadGoesOnWhereItStopped() async throws {
        pc.add("a", "big.bin", Data("0123456789".utf8), [.lost(after: 4)])
        let receiver = receiver()
        await receiver.pollOnce()
        #expect(await receiver.state.items.isEmpty)
        await receiver.pollOnce()
        #expect(pc.startedAt == [0, 4])
        #expect(read("big.bin") == Data("0123456789".utf8))
    }

    /// A file the computer cannot read to its end must not keep the others from coming.
    @Test func aFileThatNeverComesDoesNotBlockTheRest() async throws {
        pc.add("a", "broken.bin", Data("0123456789".utf8), Array(repeating: .lost(after: 4), count: 50))
        pc.add("b", "b.txt"); pc.add("c", "c.txt"); pc.add("d", "d.txt")
        let receiver = receiver()
        for _ in 0..<8 { await receiver.pollOnce() }
        let state = await receiver.state
        #expect(Set(state.items.map(\.name)) == ["b.txt", "c.txt", "d.txt"])
        #expect(state.failed.map(\.name) == ["broken.bin"])
    }

    @Test func aFileGoneFromTheComputerIsNamedUntilItLeavesTheList() async throws {
        pc.add("a", "a.txt", Data("x".utf8), Array(repeating: .notFound, count: 9))
        let receiver = receiver()
        for _ in 0..<3 { await receiver.pollOnce() }
        #expect(await receiver.state.failed.map(\.reason) == [.gone])
        pc.takeOffTheList("a")
        await receiver.pollOnce()
        #expect(await receiver.state.failed.isEmpty)
    }

    @Test func aFullPhoneSaysSoAtOnceAndTakesWhatFits() async throws {
        pc.add("a", "movie.mov", Data(count: 9_000), [.full])
        pc.add("b", "b.txt")
        let receiver = receiver()
        await receiver.pollOnce()
        #expect(await receiver.state.failed.map(\.reason) == [.phoneFull])
        #expect(await receiver.state.items.map(\.name) == ["b.txt"])

        let other = Receiver(link: pc, saver: FolderSaver(files: ReceivedFiles(folder: documents)), folder: test.folder.appending(path: "other"), freeSpace: { 1_000 })
        await other.pollOnce()
        #expect(await other.state.failed.map(\.reason) == [.phoneFull])
        #expect(pc.downloads.count == 2) // not even asked for
    }

    @Test func whatIsAddedDuringALongDownloadComesToo() async throws {
        pc.add("film", "film.mov"); pc.makeSlow("film", .seconds(4))
        let receiver = receiver()
        async let all: Void = receiver.pollOnce()
        try await until { pc.downloads == ["film"] }
        pc.add("b", "b.txt")
        try await until { !pc.acked.isEmpty }
        #expect(pc.acked == ["b"]) // the film is still on its way
        await all
        #expect(pc.acked == ["b", "film"] && pc.downloads.count == 2)
    }

    @Test func tryAgainDuringALongDownloadWorks() async throws {
        pc.add("film", "film.mov"); pc.makeSlow("film", .seconds(4))
        pc.add("b", "b.txt", Data("b".utf8), [.full])
        let receiver = receiver()
        async let all: Void = receiver.pollOnce()
        try await until { await !receiver.state.failed.isEmpty }
        #expect(await receiver.state.failed.map(\.name) == ["b.txt"])
        await receiver.retryFailed()
        try await until { !pc.acked.isEmpty }
        #expect(pc.acked == ["b"]) // the film is still on its way
        await all
    }

    /// Each fits alone, both do not.
    @Test func theRoomOfTheOtherDownloadIsNotGivenAway() async throws {
        let size = 60_000
        pc.add("a", "a.mov", Data(count: size)); pc.makeSlow("a", .milliseconds(300))
        pc.add("b", "b.mov", Data(count: size)); pc.makeSlow("b", .milliseconds(300))
        let receiver = receiver(freeSpace: { Receiver.reserve + 100_000 })
        await receiver.pollOnce()
        #expect(await receiver.state.items.count == 1)
        #expect(await receiver.state.failed.map(\.reason) == [.phoneFull])
    }

    @Test func aPartNobodyNeedsIsDeleted() async throws {
        pc.add("a", "big.bin", Data("0123456789".utf8), [.lost(after: 4)])
        let receiver = receiver()
        let bytes = { try FileManager.default.subpathsOfDirectory(atPath: test.folder.appending(path: "receive").path).filter { $0.hasSuffix(".bin") }.count }
        await receiver.pollOnce()
        #expect(try bytes() == 1)
        pc.takeOffTheList("a")
        await receiver.pollOnce()
        #expect(try bytes() == 0)
    }

    @Test func aSecondFileOfTheSameNameShowsItsOwnName() async throws {
        pc.add("a", "a.txt")
        let receiver = receiver()
        await receiver.pollOnce()
        pc.add("b", "a.txt")
        await receiver.pollOnce()
        #expect(await receiver.state.items.map(\.name) == ["a (1).txt", "a.txt"])
    }

    @Test func theComputerAwayIsNotAFailure() async throws {
        pc.add("a", "a.txt")
        pc.set(isAway: true)
        let receiver = receiver()
        for _ in 0..<5 { await receiver.pollOnce() }
        #expect(await receiver.state.failed.isEmpty)
        pc.set(isAway: false)
        await receiver.pollOnce()
        #expect(pc.acked == ["a"])
    }

    @Test func clearingTheListKeepsTheFiles() async throws {
        pc.add("a", "a.txt")
        let receiver = receiver()
        await receiver.pollOnce()
        await receiver.clearHistory()
        #expect(await receiver.state.items.isEmpty)
        #expect(read("a.txt") != nil)
        #expect(await self.receiver().state.items.isEmpty)
    }

    @Test func historyNewestFirstMax500() throws {
        var store = ReceivedStore(file: test.folder.appending(path: "received.json"))
        try FileManager.default.createDirectory(at: test.folder, withIntermediateDirectories: true)
        for i in 0..<510 { store.add(ReceivedItem(name: "\(i)", size: 1, target: .photos), waitingFor: "\(i)") }
        #expect(store.items.count == 500 && store.items.first?.name == "509")
        #expect(store.unconfirmed.count == 510)
        let again = ReceivedStore(file: test.folder.appending(path: "received.json"))
        #expect(again.items == store.items && again.unconfirmed == store.unconfirmed)
    }
}

@Suite struct ReceivedFilesTests {
    private let test = TestFiles()
    private var documents: URL { test.folder.appending(path: "Documents") }

    private func take(_ name: String) throws -> String { try ReceivedFiles(folder: documents).take(test.make("part", bytes: 3), name: name) }

    @Test func takenNameGetsNumber() throws {
        #expect(try take("a.txt") == "a.txt")
        #expect(try take("a.txt") == "a (1).txt")
        #expect(try take("a.txt") == "a (2).txt")
        #expect(try take("README") == "README")
        #expect(try take("README") == "README (1)")
    }

    @Test func aFolderStaysAFolder() throws {
        #expect(try take("Trip/day 1/plan.pdf") == "Trip/day 1/plan.pdf")
        #expect(try take("Trip/day 1/plan.pdf") == "Trip/day 1/plan (1).pdf")
    }

    /// 255 bytes are the most, and the number needs some of them.
    @Test(arguments: 250...255) func aTakenLongNameGetsNumber(_ bytes: Int) throws {
        let name = String(repeating: "a", count: bytes - 4) + ".pdf"
        #expect(try take(name) == name)
        let second = try take(name)
        #expect(second != name && second.hasSuffix(" (1).pdf") && second.utf8.count <= 255)
        #expect(try take(name).hasSuffix(" (2).pdf"))
    }

    @Test func aFolderNamedLikeAFileGetsNumber() throws {
        #expect(try take("Trip") == "Trip")
        #expect(try take("Trip/a.txt") == "Trip (1)/a.txt")
        #expect(try take("Trip/day/b.txt") == "Trip (1)/day/b.txt")
    }

    @Test(arguments: [("../../evil.txt", "evil.txt"), ("/etc/passwd", "etc/passwd"), ("a/../../b.txt", "a/b.txt"), ("..", "file"), ("", "file"), ("./ok.txt", "ok.txt")])
    func nothingLeavesTheFolder(_ name: String, _ place: String) throws {
        #expect(try take(name) == place)
        #expect(FileManager.default.fileExists(atPath: documents.appending(path: place).path))
    }

    /// Windows counts letters, the iPhone bytes: 200 Arabic letters are 400 of them, and 255 is the most.
    @Test func aLongArabicNameFits() throws {
        let saved = try take(String(repeating: "ص", count: 200) + ".pdf")
        #expect(saved.utf8.count <= 255 && saved.hasPrefix("صص") && saved.hasSuffix(".pdf"))
    }
}

@Suite struct KindsTests {
    @Test(arguments: ["a.jpg", "a.JPEG", "a.png", "a.gif", "a.webp", "a.heic", "a.HEIF", "a.mp4", "a.MOV", "a.m4v", "Trip/b.jpg"])
    func photoExtensionsGoToPhotos(_ name: String) { #expect(Kinds.target(for: name) == .photos) }

    @Test(arguments: ["a.pdf", "a.mkv", "a.mp3", "a", "jpg", "a.zip", "a.jpg.exe"])
    func theRestGoesToFiles(_ name: String) { #expect(Kinds.target(for: name) == .files) }

    @Test(arguments: ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"])
    func audioExtensionsRecognised(_ ext: String) { #expect(Kinds.isAudio("a.\(ext)") && Kinds.isAudio("B.\(ext.uppercased())")) }

    @Test func aVideoIsNotAPhoto() { #expect(Kinds.isVideo("a.MOV") && Kinds.isVideo("a.mp4") && !Kinds.isVideo("a.jpg") && !Kinds.isAudio("a.mp4")) }
}

#if os(macOS)
/// Files from the computer, as the PC really sends them.
@Suite struct ReceiveContract {
    private let test = TestFiles()

    /// Queues the files for this phone, as "Send" on the computer does.
    private func queue(_ files: [URL], on pc: PC, for device: String) async throws {
        let paths = String(decoding: try JSONEncoder().encode(files.map(\.path)), as: UTF8.self)
        try await pc.command("queue", "\"deviceId\":\"\(device)\",\"paths\":\(paths)")
    }

    private final class Highest: @unchecked Sendable {
        private let lock = NSLock()
        private var n: [Int64] = []
        func add(_ new: Int64) { lock.withLock { n.append(new) } }
        var all: [Int64] { lock.withLock { n } }
    }

    @Test func outboxListsQueuedFiles() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        #expect(try await phone.client.outbox().isEmpty)
        try await queue([test.make("a.bin", bytes: 10), test.make("صورة + 1.jpg", bytes: 20)], on: pc, for: phone.deviceID)
        let files = try await phone.client.outbox()
        #expect(files.map(\.name) == ["a.bin", "صورة + 1.jpg"])
        #expect(files.map(\.size) == [10, 20])
    }

    @Test func downloadGivesExactBytesAndStaysUntilAck() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        let original = try test.make("a.bin", bytes: 5_000_000)
        try await queue([original], on: pc, for: phone.deviceID)
        let item = try #require(try await phone.client.outbox().first)
        let file = test.folder.appending(path: "part"), heard = Highest()
        try await phone.client.download(item, to: file) { heard.add($0) }
        #expect(try TestFiles.sha(file) == TestFiles.sha(original))
        #expect(heard.all.count > 1 && heard.all == heard.all.sorted() && heard.all.last == 5_000_000)
        #expect(try await phone.client.outbox() == [item])
        try await phone.client.ack(id: item.id)
        #expect(try await phone.client.outbox().isEmpty)
        await #expect(throws: PCError.notFound) { try await phone.client.ack(id: item.id) }
    }

    @Test func downloadGoesOnFromAPart() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        let original = try test.make("a.bin", bytes: 300_000)
        try await queue([original], on: pc, for: phone.deviceID)
        let item = try #require(try await phone.client.outbox().first)
        let file = test.folder.appending(path: "part"), heard = Highest()
        try Data(contentsOf: original).prefix(120_000).write(to: file)
        try await phone.client.download(item, to: file) { heard.add($0) }
        #expect(try TestFiles.sha(file) == TestFiles.sha(original))
        #expect(heard.all.first.map { $0 > 120_000 } == true)
    }

    /// Not every lost connection is a URLError. The part stays, and the next try goes on from there.
    @Test func aResetConnectionIsALostOne() async throws {
        final class Reset: URLProtocol, @unchecked Sendable {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() { client?.urlProtocol(self, didFailWithError: NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNRESET))) }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Reset.self]
        let client = PCClient(address: PCAddress(host: "127.0.0.1", port: 9), token: nil, transport: URLSessionTransport(configuration: configuration))
        let file = try test.make("part", bytes: 100)
        await #expect(throws: PCError.unreachable) { try await client.download(OutboxFile(id: "a", name: "a", size: 200), to: file, progress: nil) }
        #expect(try Data(contentsOf: file).count == 100)
    }

    /// The file was changed on the computer after its first half was here.
    @Test func aPartOfAnotherFileIsRefused() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        let original = try test.make("a.bin", bytes: 300_000)
        try await queue([original], on: pc, for: phone.deviceID)
        let item = try #require(try await phone.client.outbox().first)
        let file = test.folder.appending(path: "part")
        try Data(count: 100).write(to: file)
        _ = try test.make("a.bin", bytes: 200_000)
        await #expect(throws: PCError.changed) { try await phone.client.download(item, to: file, progress: nil) }
        #expect(try Data(contentsOf: file).count == 100)
        try FileManager.default.removeItem(at: file)
        try await phone.client.download(item, to: file, progress: nil) // from the start it is just a newer file
        #expect(try Data(contentsOf: file).count == 200_000)
    }

    /// Without a range the computer app fails on an empty file.
    @Test func anEmptyFileArrivesAndTheComputerGoesOn() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        try await queue([test.make("empty.txt", bytes: 0)], on: pc, for: phone.deviceID)
        let item = try #require(try await phone.client.outbox().first)
        let file = test.folder.appending(path: "part")
        try await phone.client.download(item, to: file, progress: nil)
        #expect(try Data(contentsOf: file).isEmpty)
        #expect(try await phone.client.me() == "DESKTOP-ONE")
    }

    @Test func aFileGoneFromTheComputerIsNotFound() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        let original = try test.make("a.bin", bytes: 10)
        try await queue([original], on: pc, for: phone.deviceID)
        let item = try #require(try await phone.client.outbox().first)
        try FileManager.default.removeItem(at: original)
        let file = test.folder.appending(path: "part")
        await #expect(throws: PCError.notFound) { try await phone.client.download(item, to: file, progress: nil) }
        #expect(try Data(contentsOf: file).isEmpty) // not the text of the error
    }

    /// Files and a whole folder from the real server to the folder of the Files app.
    @Test(.timeLimit(.minutes(1))) func everythingArrivesOnce() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        var hashes: [String] = []
        let trip = test.folder.appending(path: "Trip/day 1")
        try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
        for i in 0..<8 { hashes.append(try TestFiles.sha(test.make("Trip/\(i % 2 == 0 ? "day 1/" : "")\(i).bin", bytes: i * 200_000))) }
        let twin = try test.make("twin.bin", bytes: 50_000)
        try await queue([test.folder.appending(path: "Trip"), twin, twin], on: pc, for: phone.deviceID)
        let documents = test.folder.appending(path: "Documents")
        let receiver = Receiver(link: phone.client, saver: FolderSaver(files: ReceivedFiles(folder: documents)), folder: test.folder.appending(path: "receive"))
        await receiver.pollOnce()
        #expect(try await phone.client.outbox().isEmpty)
        let state = await receiver.state
        #expect(state.failed.isEmpty && state.items.count == 10)
        for i in 0..<8 { #expect(try TestFiles.sha(documents.appending(path: "Trip/\(i % 2 == 0 ? "day 1/" : "")\(i).bin")) == hashes[i]) }
        #expect(try TestFiles.sha(documents.appending(path: "twin (1).bin")) == TestFiles.sha(twin))
    }
}
#endif
