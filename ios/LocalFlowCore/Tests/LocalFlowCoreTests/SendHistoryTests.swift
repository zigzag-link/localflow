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

    @Test func itDoesNotGrowForEver() {
        var history = SendHistory(file: file)
        for i in 0..<(SendHistory.limit + 5) { history.put(send(i)) }
        #expect(history.sends.count == SendHistory.limit)
        #expect(history.sends.first?.sent == SendHistory.limit + 4)
    }
}
