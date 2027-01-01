import Foundation
import Testing
@testable import LocalFlowCore

/// Hands out files after a delay, like the photo picker.
struct TestSource: ItemSource {
    struct File { var url: URL; var name: String?; var delay: Double; var isInCloud = false }
    var files: [UUID: File]
    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        guard let f = files[item.id] else { throw NotScripted() }
        if f.isInCloud, !mayDownload { throw OnlyInCloud() }
        if f.delay > 0 { try await Task.sleep(for: .seconds(f.delay)) }
        let copy = folder.appending(path: "\(item.id).\(f.url.pathExtension)")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: f.url, to: copy)
        return PreparedFile(file: copy, suggestedName: f.name)
    }
}

/// Finishes its copy even when nobody waits for it any more, as the photo library does.
struct StubbornSource: ItemSource {
    let source: TestSource
    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        try await Task.detached { try await source.prepare(item, into: folder, mayDownload: mayDownload) }.value
    }
}

/// Remembers for each file it was asked for whether it might download it.
final class LoggingSource: ItemSource, @unchecked Sendable {
    private let source: TestSource
    private let lock = NSLock()
    private var log: [Bool] = []
    init(_ source: TestSource) { self.source = source }
    var downloads: [Bool] { lock.withLock { log } }
    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        lock.withLock { log.append(mayDownload) }
        return try await source.prepare(item, into: folder, mayDownload: mayDownload)
    }
}

extension SendEngine {
    func start(_ ids: [UUID], assetIDs: [String?], source: TestSource) { start(zip(ids, assetIDs).map { SendItem(id: $0, batch: UUID(), assetID: $1) }, source: source) }
}

/// A PC that keeps to the rules, with room for trouble.
actor FakePC: PCLink {
    private(set) var offers: [String: [OfferFile]] = [:]
    private(set) var saved: [String: Set<Int>] = [:]
    private(set) var uploads: [(name: String, offset: Int64, at: Date)] = []
    private(set) var canceled: [String] = []
    var answer: OfferState = .accepted
    var asks = false
    /// Runs before an upload counts as arrived; may throw.
    var trouble: (@Sendable (_ name: String, _ row: Int, _ nth: Int) async throws -> Void)?
    var receipt: [Int]?
    private var isGone = false

    func leave() { isGone = true }
    func set(answer: OfferState = .accepted, asks: Bool = false, receipt: [Int]? = nil, trouble: (@Sendable (String, Int, Int) async throws -> Void)? = nil) {
        self.answer = answer; self.asks = asks; self.receipt = receipt; self.trouble = trouble
    }

    var savedNames: [String] { offers.flatMap { id, files in (saved[id] ?? []).map { files[$0].name } }.sorted() }

    func offer(_ files: [OfferFile]) async throws -> Offer {
        let id = "o\(offers.count)"
        offers[id] = files
        return Offer(id: id, state: asks ? .pending : answer)
    }
    func offerState(id: String) async throws -> OfferState { answer }
    func cancelOffer(id: String) async throws -> [Int] {
        if isGone { throw PCError.unreachable }
        canceled.append(id)
        if let receipt { saved[id] = Set(receipt); self.receipt = nil; return receipt }
        return Array(saved[id] ?? [])
    }
    func uploadStatus(offer: String, name: String) async throws -> UploadStatus { UploadStatus(received: 0, canceled: false) }
    func upload(offer: String, name: String, row: Int, offset: Int64, bodyFile: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String {
        uploads.append((name, offset, Date()))
        let nth = uploads.count { $0.name == name }
        guard !canceled.contains(offer) else { throw PCError.offerNotAccepted }
        try await trouble?(name, row, nth)
        guard !canceled.contains(offer) else { throw PCError.offerNotAccepted }
        saved[offer, default: []].insert(row)
        return name
    }
}

@Suite struct SendEngineTests {
    let files = TestFiles()

    /// `patient`: as in the app, one offer when everything will be ready within seconds.
    private func engine(_ link: any PCLink, patient: Bool = true, save: Double = 0.02, ahead: Int64 = 1_500_000_000, library: (any ItemSource)? = nil, record: SentRecord? = nil, arrived: @escaping @Sendable (SendItem) -> Void = { _ in }, freeSpace: @escaping @Sendable () -> Int64 = { .max }) throws -> SendEngine {
        var timing = SendEngine.Timing()
        timing.second = 0.01
        timing.tick = 0.01
        timing.approvalPoll = 0.005
        timing.slowAfter = 0.15
        timing.stuckAfter = 0.4
        timing.stopLimit = 0.5
        timing.save = save
        timing.aheadLimit = ahead
        var planner = OfferPlanner()
        if !patient { planner.waitForAllBelow = 0 }
        return try SendEngine(link: link, folder: files.folder.appending(path: "engine"), planner: planner, timing: timing, library: library, record: record, arrived: arrived, freeSpace: freeSpace)
    }

    /// Files named f000.bin and so on.
    private func source(_ count: Int, bytes: Int = 100, delay: (Int) -> Double = { _ in 0 }) throws -> (ids: [UUID], source: TestSource) {
        let ids = (0..<count).map { _ in UUID() }
        var all: [UUID: TestSource.File] = [:]
        for (i, id) in ids.enumerated() {
            let name = String(format: "f%03d.bin", i)
            all[id] = .init(url: try files.make(name, bytes: bytes), name: name, delay: delay(i))
        }
        return (ids, TestSource(files: all))
    }

    private func until(_ engine: SendEngine, seconds: Double = 20, _ isThere: (SendProgress) -> Bool) async throws -> SendProgress {
        let end = Date() + seconds
        while Date() < end {
            let now = await engine.snapshot()
            if isThere(now) { return now }
            try await Task.sleep(for: .milliseconds(5))
        }
        let last = await engine.snapshot()
        Issue.record("still \(last)")
        return last
    }

    @Test func uploadStartsWhileTheRestIsPrepared() async throws {
        let pc = FakePC()
        let e = try engine(pc, patient: false)
        let (ids, source) = try source(100) { _ in 0.05 } // 4 at a time: over a second in all
        let started = Date()
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.sent >= 1 }
        #expect(await e.snapshot().prepared < 100)
        #expect(try await until(e) { $0.phase == .finished }.sent == 100)
        #expect(Date().timeIntervalSince(started) < 10)
        #expect(await pc.savedNames.count == 100)
        #expect(await pc.offers.count > 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.appending(path: "engine/prepared").path) == []) // copies are gone
    }

    @Test func quickPreparationMakesOneOffer() async throws {
        let pc = FakePC()
        let e = try engine(pc)
        let (ids, source) = try source(60) { _ in 0.02 }
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        #expect(try await until(e) { $0.phase == .finished }.sent == 60)
        #expect(await pc.offers.count == 1)
    }

    @Test func whenThePCAsksItAsksTwice() async throws {
        let pc = FakePC()
        await pc.set(asks: true)
        let e = try engine(pc, patient: false)
        let (ids, source) = try source(100) { _ in 0.02 }
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        #expect(try await until(e) { $0.phase == .finished }.sent == 100)
        #expect(await pc.offers.count == 2)
    }

    @Test(arguments: [(OfferState.expired, StopReason.noAnswer), (.denied, .declined)])
    func unansweredAndDeclinedOffersKeepTheFiles(_ answer: OfferState, _ reason: StopReason) async throws {
        let pc = FakePC()
        await pc.set(answer: answer, asks: true)
        let e = try engine(pc)
        let (ids, source) = try source(5)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        let stopped = try await until(e) { $0.phase == .stopped(reason) }
        #expect(stopped.sent == 0 && stopped.failed == 0 && stopped.total == 5)
        await pc.set()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 5)
        #expect(await pc.savedNames.count == 5)
    }

    /// Nobody is at the PC any more: what was accepted still goes, and only then it stops for the rest.
    @Test func anUnansweredQuestionDoesNotStopAcceptedFiles() async throws {
        let pc = FakePC()
        let slowly: @Sendable (String, Int, Int) async throws -> Void = { _, _, _ in try await Task.sleep(for: .milliseconds(100)) }
        await pc.set(asks: true, trouble: slowly)
        let e = try engine(pc)
        let (ids, source) = try source(20)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.sent >= 1 }
        await pc.set(answer: .expired, asks: true, trouble: slowly)
        let (more, moreSource) = try self.source(10)
        await e.start(more, assetIDs: more.map { _ in nil }, source: moreSource)
        let end = try await until(e) { $0.phase == .stopped(.noAnswer) }
        #expect(end.sent == 20 && end.failed == 0 && end.total == 30)
        await pc.set()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 30)
    }

    /// Library files are accepted before their copies are made: those still have to be prepared.
    @Test func acceptedFilesAreStillPreparedWithoutAnAnswer() async throws {
        let pc = FakePC()
        await pc.set(asks: true)
        let (items, source) = try library(40, delay: 0.02)
        let e = try engine(pc, library: source)
        await e.start(items, source: nil)
        _ = try await until(e) { $0.sent >= 1 }
        await pc.set(answer: .expired, asks: true)
        let (more, moreSource) = try library(10, from: 40)
        await e.start(more, source: moreSource)
        let end = try await until(e) { $0.phase == .stopped(.noAnswer) }
        #expect(end.sent == 40 && end.failed == 0 && end.total == 50)
        await pc.set()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 50)
    }

    @Test func onlyALostSendComesBack() async throws {
        let pc = FakePC()
        let isLost = Flag(true)
        await pc.set { _, _, _ in if isLost.value { throw PCError.unreachable } }
        let (items, source) = try library(5)
        let e = try engine(pc, library: source)
        await e.start(items, source: nil)
        _ = try await until(e) { $0.phase == .stopped(.unreachable) }
        await e.stop()
        isLost.value = false
        await e.comeBack()
        #expect(await e.snapshot().phase == .stopped(.byPerson))
        isLost.value = true
        await e.resume()
        _ = try await until(e) { $0.phase == .stopped(.unreachable) }
        isLost.value = false
        await e.comeBack()
        #expect(try await until(e) { $0.phase == .finished }.sent == 5)
    }

    /// Copies the PC did not accept take up the room for copies; what it did accept must get past them.
    @Test func unacceptedCopiesDoNotBlockAcceptedFiles() async throws {
        let pc = FakePC()
        let (items, source) = try library(5, bytes: 200, delay: 0.1, cloud: [0])
        let e = try engine(pc, ahead: 250, library: source)
        await e.start(items, source: nil)
        try await Task.sleep(for: .milliseconds(30)) // accepted, and the four that are on the phone are on their way
        await pc.set(answer: .expired, asks: true)
        let (more, moreSource) = try self.source(4) { _ in 0.05 }
        await e.start(more, assetIDs: more.map { _ in nil }, source: moreSource)
        let end = try await until(e) { $0.phase == .stopped(.noAnswer) }
        #expect(end.sent == 5 && end.failed == 0 && end.total == 9)
    }

    /// The answers of rows 3 and 7 get lost; the PC has row 3.
    @Test func lostAnswersAreSettledByTheReceipt() async throws {
        let pc = FakePC()
        await pc.set(receipt: [0, 1, 2, 3, 4, 5, 6, 8, 9]) { name, _, nth in
            guard name == "f003.bin" || name == "f007.bin", nth <= 2 else { return }
            throw nth == 1 ? PCError.unreachable : PCError.mismatch(canceled: false)
        }
        let e = try engine(pc)
        let (ids, source) = try source(10)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        #expect(try await until(e) { $0.phase == .finished }.sent == 10)
        #expect(await pc.canceled == ["o0"])
        let offers = await pc.offers
        #expect(offers["o1"]?.map(\.name) == ["f007.bin"])
        #expect(offers.count == 2)
    }

    @Test func stopKeepsWhatArrived() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row >= 6 { try await Task.sleep(for: .seconds(30)) } }
        let e = try engine(pc)
        let (ids, source) = try source(12)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.sent == 6 }
        await e.stop()
        let stopped = await e.snapshot()
        #expect(stopped.phase == .stopped(.byPerson))
        #expect(stopped.sent == 6 && stopped.failed == 0)
        #expect(await pc.canceled == ["o0"])
        let before = await pc.uploads.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(await pc.uploads.count == before)
        await pc.set()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 12)
        #expect(await pc.savedNames.count == 12)
    }

    /// Stopping is not the files' fault.
    @Test func stoppingOftenFailsNothing() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in try await Task.sleep(for: .seconds(30)) }
        let e = try engine(pc)
        let (ids, source) = try source(12)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        for _ in 0..<5 {
            _ = try await until(e) { $0.phase == .sending }
            await e.stop()
            #expect(await e.snapshot().failed == 0)
            await e.resume()
        }
        await pc.set()
        await e.stop()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 12)
    }

    /// One that the PC never takes ends as failed, and does not hold the others back for ever.
    @Test(arguments: [PCError.mismatch(canceled: false), .http(500)])
    func aFileThePCNeverTakesFailsAlone(_ error: PCError) async throws {
        let pc = FakePC()
        await pc.set { name, _, _ in if name == "f002.bin" { throw error } }
        let e = try engine(pc)
        let (ids, source) = try source(6)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        var end = try await until(e) { !$0.isRunning }
        for _ in 0..<5 where end.phase != .finished {
            await e.resume()
            end = try await until(e) { !$0.isRunning }
        }
        #expect(end.phase == .finished && end.sent == 5 && end.failed == 1)
    }

    @Test func removedOnThePCStopsEverything() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row == 2 { throw PCError.unauthorized } }
        let e = try engine(pc)
        let (ids, source) = try source(30) { $0 < 20 ? 0 : 0.1 }
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        let end = try await until(e) { $0.phase == .signedOut }
        #expect(end.failed == 0 && end.sent < 30)
    }

    @Test func deadConnectionGivesUpAndCanGoOn() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in throw PCError.unreachable }
        let e = try engine(pc)
        let (ids, source) = try source(6)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        let stopped = try await until(e) { $0.phase == .stopped(.unreachable) }
        #expect(stopped.sent == 0 && stopped.failed == 0)
        await pc.set()
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 6)
        #expect(await pc.savedNames.count == 6)
    }

    @Test func slowItemsDoNotHoldTheRest() async throws {
        let pc = FakePC()
        let e = try engine(pc)
        let (ids, source) = try source(44) { $0 < 4 ? 2 : 0 }
        let started = Date()
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.sent == 40 }
        #expect(Date().timeIntervalSince(started) < 1.8)
        #expect(try await until(e) { $0.phase == .finished }.sent == 44)
    }

    @Test func fullPhoneWaits() async throws {
        let pc = FakePC()
        let isFull = Flag(true)
        let e = try engine(pc, freeSpace: { isFull.value ? 1000 : .max })
        let (ids, source) = try source(5)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await e.snapshot().prepared == 0)
        #expect(await e.snapshot().isPhoneFull)
        isFull.value = false
        #expect(try await until(e) { $0.phase == .finished }.sent == 5)
    }

    /// The first one needs more space than there is; the ones behind it do not.
    @Test func aFileThatDoesNotFitLetsTheOthersPass() async throws {
        let pc = FakePC()
        let isRoomy = Flag(false)
        let (items, source) = try library(5)
        let big = SendItem(batch: UUID(), assetID: "big", part: 1, key: "big#1", name: "big.mov", size: 5000)
        let all = TestSource(files: source.files.merging([big.id: .init(url: try files.make("big.mov", bytes: 5000), name: nil, delay: 0)]) { a, _ in a })
        let e = try engine(pc, library: all, freeSpace: { isRoomy.value ? .max : 500_001_000 })
        await e.start([big] + items, source: nil)
        _ = try await until(e, seconds: 5) { $0.sent == 5 && $0.isPhoneFull }
        isRoomy.value = true
        #expect(try await until(e) { $0.phase == .finished }.sent == 6)
    }

    /// After a Wi-Fi drop nobody knows what arrived, and the offer has a file in it that does not fit.
    @Test func aFileThatDoesNotFitDoesNotHoldUpTheReceipt() async throws {
        let pc = FakePC()
        let isLost = Flag(true), isRoomy = Flag(false)
        await pc.set { _, _, _ in if isLost.value { throw PCError.unreachable } }
        let (items, source) = try library(5)
        let big = SendItem(batch: UUID(), assetID: "big", part: 1, key: "big#1", name: "big.mov", size: 5000)
        let all = TestSource(files: source.files.merging([big.id: .init(url: try files.make("big.mov", bytes: 5000), name: nil, delay: 0)]) { a, _ in a })
        let e = try engine(pc, library: all, freeSpace: { isRoomy.value ? .max : 500_001_000 })
        await e.start([big] + items, source: nil)
        _ = try await until(e) { $0.phase == .stopped(.unreachable) }
        isLost.value = false
        await e.resume()
        _ = try await until(e, seconds: 5) { $0.sent == 5 && $0.isPhoneFull }
        isRoomy.value = true
        #expect(try await until(e) { $0.phase == .finished }.sent == 6)
    }

    /// Ten accepted files wait for space; the copies made meanwhile must still be offered.
    @Test func filesThatDoNotFitDoNotHoldUpNewOnes() async throws {
        let pc = FakePC()
        let (items, source) = try library(10, bytes: 5000)
        let e = try engine(pc, ahead: 1000, library: source, freeSpace: { 500_001_000 })
        await e.start(items, source: nil)
        let (more, moreSource) = try self.source(30)
        await e.start(more, assetIDs: more.map { _ in nil }, source: moreSource)
        let end = try await until(e, seconds: 5) { $0.sent == 30 && $0.isPhoneFull }
        #expect(end.total == 40)
    }

    /// People may delete photos when they read that the phone is full.
    @Test func aBigFileWaitingForItsTurnIsNotAFullPhone() async throws {
        let pc = FakePC()
        let (items, source) = try library(2, delay: 0.3)
        let e = try engine(pc, ahead: 50, library: source)
        await e.start(items, source: nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await e.snapshot().prepared == 0)
        #expect(await e.snapshot().isPhoneFull == false)
        #expect(try await until(e) { $0.phase == .finished }.sent == 2)
    }

    // MARK: - from the photo library: sizes are known before a file is prepared

    /// Library items with their sizes told, and the source that has them.
    private func library(_ count: Int, bytes: Int = 100, delay: Double = 0, cloud: Set<Int> = [], told: Int64? = nil, from start: Int = 0) throws -> (items: [SendItem], source: TestSource) {
        let batch = UUID()
        var all: [UUID: TestSource.File] = [:]
        let url = try files.make("photo.bin", bytes: bytes)
        let items = (0..<count).map { i in
            let item = SendItem(batch: batch, assetID: "asset\(start + i)", part: 1, key: "asset\(start + i)#1", name: "f\(start + i).bin", size: told ?? Int64(bytes))
            all[item.id] = .init(url: url, name: nil, delay: delay, isInCloud: cloud.contains(i))
            return item
        }
        return (items, TestSource(files: all))
    }

    @Test func knownSizesNeedOneQuestion() async throws {
        let pc = FakePC()
        await pc.set(asks: true)
        let (items, source) = try library(200, delay: 0.01)
        let e = try engine(pc, patient: false, library: source)
        await e.start(items, source: nil)
        _ = try await until(e) { $0.sent >= 1 }
        #expect(await e.snapshot().prepared < 200) // sending while preparing
        #expect(try await until(e) { $0.phase == .finished }.sent == 200)
        #expect(await pc.offers.count == 1)
        #expect(await e.snapshot().bytesSent == 20_000)
        #expect(await e.snapshot().bytesTotal == 20_000)
    }

    /// Which upload ends first is up to the Wi-Fi, so this looks at what is fetched when.
    @Test func whatIsOnlyInICloudGoesLast() async throws {
        let pc = FakePC()
        let (items, source) = try library(40, cloud: [0, 1, 2, 3, 4, 5])
        let log = LoggingSource(source)
        let e = try engine(pc, library: log)
        await e.start(items, source: nil)
        #expect(try await until(e) { $0.phase == .finished }.sent == 40)
        // six tries without a download and the 34 others come first; four may be under way at once
        #expect(log.downloads.count == 46 && log.downloads.prefix(36).allSatisfy { !$0 })
        #expect(await pc.offers.count == 1)
    }

    @Test func onlySomeCopiesAtATime() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in try await Task.sleep(for: .milliseconds(20)) }
        let (items, source) = try library(60, bytes: 1000)
        let e = try engine(pc, ahead: 8000, library: source)
        await e.start(items, source: nil)
        var most = 0
        while await e.snapshot().phase != .finished {
            most = max(most, try FileManager.default.contentsOfDirectory(atPath: files.folder.appending(path: "engine/prepared").path).count)
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await e.snapshot().sent == 60)
        #expect(most <= 12) // eight, and those being loaded
    }

    @Test func aWrongSizeGetsAnotherOffer() async throws {
        let pc = FakePC()
        let (items, source) = try library(3, bytes: 100, told: 90)
        let e = try engine(pc, library: source)
        await e.start(items, source: nil)
        #expect(try await until(e) { $0.phase == .finished }.sent == 3)
        let last = await pc.offers.values.filter { $0.allSatisfy { $0.size == 100 } }.flatMap { $0 }
        #expect(last.count == 3)
    }

    @Test func aClosedAppGoesOnFromTheLibraryByItself() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row >= 5 { try await Task.sleep(for: .seconds(30)) } }
        let record = SentRecord(file: files.folder.appending(path: "sent.txt"))
        let (items, source) = try library(30)
        let first = try engine(pc, library: source, record: record)
        await first.start(items, source: nil)
        _ = try await until(first) { $0.sent == 5 }
        await first.save()

        await pc.set()
        let second = try engine(pc, library: source, record: record)
        #expect(await second.snapshot().needsReselect == 0)
        await second.resume()
        #expect(try await until(second) { $0.phase == .finished }.sent == 30)
        #expect(await pc.savedNames.count == 30)
        #expect((0..<30).allSatisfy { record.contains("asset\($0)#1") })
    }

    /// Files chosen in the Files app: nobody has to choose them again after the app was closed.
    @Test func aClosedAppGoesOnWithPickedFiles() async throws {
        let pc = FakePC()
        await pc.set(asks: true, trouble: { _, row, _ in if row >= 2 { try await Task.sleep(for: .seconds(30)) } })
        for i in 0..<20 { _ = try files.make("Trip/day \(i % 2)/f\(i).txt", bytes: 1000) }
        let store = files.folder.appending(path: "picked.json")
        let picked = PickedFiles(file: store)
        let first = try engine(pc, patient: false, ahead: 3000, library: picked)
        await first.start(picked.add([files.folder.appending(path: "Trip")]), source: nil)
        _ = try await until(first) { $0.sent == 2 }
        #expect(await pc.offers.count == 1) // all sizes are known, so one question
        await first.save()

        await pc.set()
        let second = try engine(pc, library: PickedFiles(file: store))
        #expect(await second.snapshot().needsReselect == 0)
        await second.resume()
        #expect(try await until(second) { $0.phase == .finished }.sent == 20)
        #expect(Set(await pc.savedNames) == Set((0..<20).map { "Trip/day \($0 % 2)/f\($0).txt" }))
    }

    /// Stopped while most of them had no copy yet.
    @Test func stoppedPickedFilesCanGoOn() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in try await Task.sleep(for: .milliseconds(30)) }
        for i in 0..<20 { _ = try files.make("Trip/f\(i).txt", bytes: 1000) }
        let picked = PickedFiles(file: files.folder.appending(path: "picked.json"))
        let e = try engine(pc, ahead: 3000, library: picked)
        await e.start(picked.add([files.folder.appending(path: "Trip")]), source: nil)
        _ = try await until(e) { $0.sent >= 2 }
        await e.stop()
        #expect(await e.snapshot().needsReselect == 0)
        await e.resume()
        #expect(try await until(e) { $0.phase == .finished }.sent == 20)
    }

    @Test func clearingForgetsAndLeavesNoCopies() async throws {
        let pc = FakePC()
        await pc.set(answer: .denied, asks: true)
        let e = try engine(pc, patient: false)
        let (ids, source) = try source(5)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.phase == .stopped(.declined) }
        await e.clear()
        #expect(await e.snapshot() == SendProgress.empty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.appending(path: "engine/prepared").path) == [])
    }

    /// The free photos are counted by what is on the PC, never by what was only chosen.
    @Test func onlyWhatArrivedUsesUpFreePhotos() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row >= 6 { try await Task.sleep(for: .seconds(30)) } }
        let free = FreePhotos(file: files.folder.appending(path: "free.txt"), limit: 10) { _ in }
        let (items, source) = try library(12)
        let e = try engine(pc, library: source, arrived: { free.arrived($0) })
        await e.start(items, source: nil)
        _ = try await until(e) { $0.sent == 6 }
        _ = await e.cancelRest()
        #expect(free.left == 4)
    }

    @Test func givingUpTheRestLeavesRoomForAnotherSend() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row >= 6 { try await Task.sleep(for: .seconds(30)) } }
        let record = SentRecord(file: files.folder.appending(path: "sent.txt"))
        let (items, source) = try library(12)
        let e = try engine(pc, library: source, record: record)
        await e.start(items, source: nil)
        _ = try await until(e) { $0.sent == 6 }
        #expect(await e.rows().uploading.isEmpty == false)
        let end = await e.cancelRest()
        #expect(end.sent == 6 && end.total == 12 && end.bytesSent == 600)
        #expect(await e.snapshot() == SendProgress.empty)
        #expect(await pc.canceled == ["o0"]) // the PC does not wait for the rest
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.appending(path: "engine/prepared").path) == [])
        #expect(record.count == 6) // what arrived is not "not sent yet"
        await pc.set()
        await e.start(items.filter { !record.contains($0.key!) }, source: nil)
        #expect(try await until(e) { $0.phase == .finished }.sent == 6)
        #expect(record.count == 12)
    }

    @Test func givingUpWorksWhenThePCIsGone() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in throw PCError.unreachable }
        let e = try engine(pc)
        let (ids, source) = try source(6)
        await e.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(e) { $0.phase == .stopped(.unreachable) }
        await pc.leave()
        await e.cancelRest()
        #expect(await e.snapshot() == SendProgress.empty)
    }

    @Test func aCopyThatComesTooLateIsDeleted() async throws {
        let (items, source) = try library(4, delay: 0.2)
        let e = try engine(FakePC(), library: StubbornSource(source: source))
        await e.start(items, source: nil)
        try await Task.sleep(for: .milliseconds(50))
        await e.cancelRest()
        try await Task.sleep(for: .milliseconds(600))
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.appending(path: "engine/prepared").path) == [])
    }

    @Test func choosingTheSameTwiceSendsItOnce() async throws {
        let pc = FakePC()
        await pc.set { _, _, _ in try await Task.sleep(for: .milliseconds(30)) }
        let (items, source) = try library(20)
        let e = try engine(pc, library: source)
        await e.start(items, source: nil)
        await e.start(items.map { SendItem(batch: UUID(), assetID: $0.assetID, part: 1, key: $0.key, name: $0.name, size: $0.size) }, source: nil)
        #expect(try await until(e) { $0.phase == .finished }.total == 20)
    }

    @Test(.timeLimit(.minutes(1))) func twelveThousandFiles() async throws {
        let pc = FakePC()
        let (items, source) = try library(12_000, bytes: 10)
        let e = try engine(pc, library: source)
        let started = Date()
        await e.start(items, source: nil)
        #expect(try await until(e, seconds: 50) { $0.phase == .finished }.sent == 12_000)
        #expect(await pc.offers.values.map(\.count).sorted() == [2000, 5000, 5000])
        print("12,000 files in \(Date().timeIntervalSince(started)) s")
    }

    @Test func itemsThatCannotBeLoadedFailAlone() async throws {
        let pc = FakePC()
        let e = try engine(pc)
        let (ids, source) = try source(3)
        await e.start(ids + [UUID()], assetIDs: [nil, nil, nil, "lost"], source: source)
        let end = try await until(e) { $0.phase == .finished }
        #expect(end.sent == 3 && end.failed == 1)
        #expect(await e.items().last?.problem != nil)
    }

    /// Nobody waits before closing the app when everything is there.
    @Test func aFinishedSendIsStillFinishedWhenTheAppDiesAtOnce() async throws {
        let first = try engine(FakePC(), save: 30)
        let (ids, source) = try source(3)
        await first.start(ids, assetIDs: ids.map { _ in nil }, source: source)
        _ = try await until(first) { $0.phase == .finished }

        let end = await (try engine(FakePC())).snapshot()
        #expect(end.phase == .finished && end.sent == 3)
    }

    @Test func relaunchGoesOnAndNamesWhatIsMissing() async throws {
        let pc = FakePC()
        await pc.set { _, row, _ in if row >= 3 { try await Task.sleep(for: .seconds(30)) } }
        let first = try engine(pc)
        let (ids, source) = try source(12) { $0 < 5 ? 0 : 30 }
        await first.start(ids, assetIDs: ids.indices.map { "asset\($0)" }, source: source)
        _ = try await until(first) { $0.sent == 3 && $0.prepared == 5 }
        await first.save() // the app dies here

        await pc.set()
        let second = try engine(pc)
        #expect(await second.snapshot().phase == .stopped(.relaunched))
        #expect(await second.snapshot().needsReselect == 7)
        await second.resume()
        let end = try await until(second) { $0.phase == .finished }
        #expect(end.sent == 5 && end.needsReselect == 7)
        #expect(await second.items().filter { $0.state == .needsReselect }.compactMap(\.assetID).count == 7)
        #expect(await pc.savedNames == ["f000.bin", "f001.bin", "f002.bin", "f003.bin", "f004.bin"])

        let (newIDs, again) = try self.source(7)
        await second.start(newIDs, assetIDs: (5..<12).map { "asset\($0)" }, source: again)
        let all = try await until(second) { $0.phase == .finished && $0.needsReselect == 0 }
        #expect(all.sent == 12 && all.total == 12) // still one send, with what had arrived before
    }
}

extension SendProgress {
    var isRunning: Bool { if case .stopped = phase { false } else { phase != .finished } }

    /// Idle, with nothing known: an empty sum of sizes is 0, not unknown.
    static var empty: SendProgress { var p = SendProgress(); p.bytesTotal = 0; return p }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
}

#if os(macOS)
/// The first upload of some files goes wrong on the wire.
struct TroubledTransport: HTTPTransport {
    let good = URLSessionTransport()
    let trouble: @Sendable (URLRequest, URL) throws -> Bool // true: this one is lost
    func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        if let bodyFile, try trouble(request, bodyFile) { throw URLError(.networkConnectionLost) }
        return try await good.send(request, bodyFile: bodyFile, progress: progress)
    }
    func download(_ request: URLRequest, to file: URL, check: @escaping @Sendable (HTTPURLResponse) throws -> Void, progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse {
        try await good.download(request, to: file, check: check, progress: progress)
    }
}

/// The engine against the PC's real server.
@Suite struct SendEngineContract {
    let files = TestFiles()

    private func run(_ pc: PC, count: Int, bytes: Int, transport: any HTTPTransport = URLSessionTransport(), during: (SendEngine) async throws -> Void = { _ in }) async throws -> (SendProgress, [PC.Reply.File], [String]) {
        let phone = try await pc.pairedClient()
        let client = PCClient(address: pc.address, token: phone.token, transport: transport)
        let engine = try SendEngine(link: client, folder: files.folder.appending(path: "engine"))
        let ids = (0..<count).map { _ in UUID() }
        var all: [UUID: TestSource.File] = [:]
        var hashes: [String] = []
        for (i, id) in ids.enumerated() {
            let url = try files.make("p\(i).bin", bytes: bytes)
            hashes.append(try TestFiles.sha(url))
            all[id] = .init(url: url, name: "p\(i).bin", delay: 0)
        }
        await engine.start(ids, assetIDs: ids.map { _ in nil }, source: TestSource(files: all))
        try await during(engine)
        for _ in 0..<1200 where await engine.snapshot().phase != .finished { try await Task.sleep(for: .milliseconds(50)) }
        return (await engine.snapshot(), try await pc.command("list").files ?? [], hashes)
    }

    @Test(.timeLimit(.minutes(2))) func everyFileArrivesOnce() async throws {
        let pc = try await PC.start()
        try await pc.command("autoAccept", "\"on\":true")
        let (end, saved, hashes) = try await run(pc, count: 300, bytes: 10_000)
        #expect(end.sent == 300)
        #expect(saved.map(\.sha256).sorted() == hashes.sorted())
        #expect(!saved.contains { $0.name.contains("(") })
    }

    @Test(.timeLimit(.minutes(2))) func cutConnectionResumesABigFile() async throws {
        let pc = try await PC.start()
        try await pc.command("autoAccept", "\"on\":true")
        let isFirst = Flag(true), resumed = Flag(false)
        let transport = TroubledTransport { request, file in
            let query = request.url!.query()!
            if isFirst.value { isFirst.value = false; try RawUpload(request, file: file, bytes: 10_000_000).cut(); return true }
            if !query.contains("offset=0") { resumed.value = true }
            return false
        }
        let (end, saved, hashes) = try await run(pc, count: 1, bytes: 40_000_000, transport: transport)
        #expect(end.sent == 1)
        #expect(saved.map(\.sha256) == hashes)
        #expect(resumed.value)
    }

    /// The phone left the Wi-Fi: the PC still holds the row for a connection that says nothing any more.
    @Test(.timeLimit(.minutes(2))) func aStalledRowIsNotCountedAsSaved() async throws {
        let pc = try await PC.start()
        try await pc.command("autoAccept", "\"on\":true")
        let stalled = Held()
        let transport = TroubledTransport { request, file in
            guard request.url!.query()!.contains("name=p2.bin"), stalled.upload == nil else { return false }
            stalled.upload = try RawUpload(request, file: file, bytes: 0)
            return true
        }
        let (end, saved, hashes) = try await run(pc, count: 6, bytes: 50_000, transport: transport)
        #expect(end.sent == 6)
        #expect(saved.filter { !$0.name.hasSuffix(".part") }.map(\.sha256).sorted() == hashes.sorted())
        stalled.upload?.cut()
    }

    @Test(.timeLimit(.minutes(2))) func aPCRestartInTheMiddle() async throws {
        let pc = try await PC.start()
        try await pc.command("autoAccept", "\"on\":true")
        let (end, saved, hashes) = try await run(pc, count: 60, bytes: 300_000) { engine in
            while await engine.snapshot().sent < 20 { try await Task.sleep(for: .milliseconds(2)) }
            try await pc.command("restart")
        }
        #expect(end.sent == 60)
        #expect(Set(saved.filter { !$0.name.hasSuffix(".part") }.map(\.sha256)) == Set(hashes))
    }

    @Test(.timeLimit(.minutes(2))) func twoQuestionsAtMost() async throws {
        let pc = try await PC.start()
        try await pc.command("offers", "\"answer\":true")
        let (end, _, _) = try await run(pc, count: 80, bytes: 1000)
        #expect(end.sent == 80)
        #expect(try await pc.command("prompts").count ?? 99 <= 2)
    }
}

final class Held: @unchecked Sendable { var upload: RawUpload? }
#endif
