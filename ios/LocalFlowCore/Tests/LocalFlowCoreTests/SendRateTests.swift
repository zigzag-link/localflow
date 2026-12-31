import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct SendRateTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func rate(_ samples: [(Double, Int64)]) -> SendRate {
        var r = SendRate()
        for (t, bytes) in samples { r.add(bytes, at: start + t) }
        return r
    }

    @Test func nothingIsSaidTooSoon() {
        #expect(rate([]).bytesPerSecond == nil)
        #expect(rate([(0, 0), (1, 20)]).bytesPerSecond == nil)
        #expect(rate([(0, 0), (1, 20)]).secondsLeft(of: 100) == nil)
    }

    @Test func speedAndTimeLeft() {
        let r = rate([(0, 0), (1, 20), (2, 40), (4, 80)])
        #expect(r.bytesPerSecond == 20)
        #expect(r.secondsLeft(of: 180) == 5)
        #expect(r.secondsLeft(of: 80) == nil)
    }

    @Test func onlyTheLastSecondsCount() {
        // a second at 1000, then 30 seconds at 10
        var samples: [(Double, Int64)] = [(0, 0), (1, 1000)]
        for t in 2...31 { samples.append((Double(t), 1000 + Int64(t - 1) * 10)) }
        #expect(rate(samples).bytesPerSecond == 10)
    }

    @Test func aStandstillHasNoTimeLeft() {
        let r = rate([(0, 50), (5, 50), (12, 50)])
        #expect(r.bytesPerSecond == nil)
        #expect(r.secondsLeft(of: 100) == nil)
    }

    @Test func lessThanBeforeStartsOver() {
        #expect(rate([(0, 0), (5, 500), (6, 100)]).bytesPerSecond == nil)
        #expect(rate([(0, 0), (5, 500), (6, 100), (8, 140)]).bytesPerSecond == 20)
    }
}
