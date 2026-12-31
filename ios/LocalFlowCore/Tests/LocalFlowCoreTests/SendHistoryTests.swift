import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct SendHistoryTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString).json")
    private func send(_ sent: Int, id: UUID = UUID(), failed: Int = 0) -> PastSend {
        PastSend(id: id, date: Date(timeIntervalSince1970: 1_000), pcName: "PC", sent: sent, failed: failed, bytes: 5, outcome: .done)
    }

    @Test func newestFirstAndKeptOnDisk() {
        var history = SendHistory(file: file)
        #expect(history.sends == [])
        history.put(send(1))
        history.put(send(2))
        #expect(history.sends.map(\.sent) == [2, 1])
        #expect(SendHistory(file: file).sends == history.sends)
        history.clear()
        #expect(SendHistory(file: file).sends == [])
    }

    @Test func triedAgainIsStillOneSend() {
        var history = SendHistory(file: file)
        let id = UUID()
        history.put(send(212, id: id, failed: 2))
        history.put(send(214, id: id))
        #expect(history.sends.map(\.sent) == [214])
        #expect(history.sends.first?.failed == 0)
    }

    @Test func theDateIsThatOfTheLastFileThatArrived() {
        var history = SendHistory(file: file)
        let first = send(998, failed: 2)
        history.put(first)
        var closed = first
        closed.date += 86_400
        history.put(closed)
        #expect(history.sends == [first])
        closed.sent = 999
        history.put(closed)
        #expect(history.sends == [closed])
    }

    /// People delete by "Done": failed, not ready and canceled on the PC are all not there.
    @Test func whateverDidNotArriveIsCounted() {
        var p = SendProgress()
        p.phase = .finished; p.total = 597; p.sent = 208; p.failed = 1; p.needsReselect = 388; p.canceled = 3
        #expect(PastSend(id: UUID(), pcName: "PC", p, .done).failed == 392)
        #expect(!p.isComplete)
        p.sent = 597; p.failed = 0; p.needsReselect = 0
        #expect(!p.isComplete && p.missing == 3)
        p.canceled = 0
        #expect(p.isComplete)
        #expect(!SendProgress().isComplete)
        p = SendProgress(); p.phase = .finished; p.canceled = 1
        #expect(!p.isComplete) // never "all 0 files"
    }

    @Test func itDoesNotGrowForEver() {
        var history = SendHistory(file: file)
        for i in 0..<(SendHistory.limit + 5) { history.put(send(i)) }
        #expect(history.sends.count == SendHistory.limit)
        #expect(history.sends.first?.sent == SendHistory.limit + 4)
    }
}
