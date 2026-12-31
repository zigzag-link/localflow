import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct OfferPlannerTests {
    let planner = OfferPlanner()
    let start = Date(timeIntervalSince1970: 0)

    private func items(prepared: Int, waiting: Int, active: Int = 0) -> [SendItem] {
        func make(_ n: Int, _ state: FileState) -> [SendItem] { (0..<n).map { _ in var i = SendItem(batch: UUID()); i.state = state; if state == .offered { i.offerID = "o" }; return i } }
        return make(active, .offered) + make(prepared, .prepared) + make(waiting, .picked)
    }

    private func next(_ items: [SendItem], waiting: Bool = false, asks: Bool = false, made: Int = 0, after: Double = 0, rate: Double? = nil, stuck: Set<UUID> = []) -> Int? {
        planner.next(OfferPlanner.Situation(items: items, isWaitingForApproval: waiting, pcAsks: asks, offersMade: made, firstPreparedAt: start,
                                            preparedPerSecond: rate, stuck: stuck, now: start + after))?.count
    }

    @Test func firstOffer() {
        #expect(next(items(prepared: 19, waiting: 900), after: 1) == nil)
        #expect(next(items(prepared: 20, waiting: 900), after: 1) == 20)
        #expect(next(items(prepared: 3, waiting: 900), after: 2) == 3)
        #expect(next(items(prepared: 1, waiting: 0)) == 1)
        #expect(next(items(prepared: 0, waiting: 5), after: 9) == nil)
    }

    @Test func quickPreparationWaitsForEverything() {
        #expect(next(items(prepared: 50, waiting: 250), after: 3, rate: 100) == nil)
        #expect(next(items(prepared: 300, waiting: 0), after: 3, rate: 100) == 300)
        #expect(next(items(prepared: 50, waiting: 950), after: 3, rate: 25) == 50)
    }

    @Test func oneQuestionAtATime() { #expect(next(items(prepared: 50, waiting: 0), waiting: true) == nil) }

    @Test func laterOffers() {
        #expect(next(items(prepared: 50, waiting: 100, active: 9), made: 1) == nil)
        #expect(next(items(prepared: 50, waiting: 100, active: 8), made: 1) == 50)
        #expect(next(items(prepared: 50, waiting: 0, active: 100), made: 1) == 50)
    }

    @Test func whenThePCAsksThereAreTwoOffers() {
        #expect(next(items(prepared: 500, waiting: 1, active: 0), asks: true, made: 1) == nil)
        #expect(next(items(prepared: 980, waiting: 0, active: 0), asks: true, made: 1) == 980)
    }

    @Test func stuckItemsDoNotHoldTheLastOffer() {
        let all = items(prepared: 10, waiting: 1)
        #expect(next(all, asks: true, made: 1, stuck: [all[10].id]) == 10)
    }

    @Test func neverMoreThan5000() { #expect(next(items(prepared: 6000, waiting: 0)) == 5000) }

    /// 25 prepared and 5 sent a second, on a PC that accepts by itself.
    @Test func thousandPhotosMakeAtMostSixOffers() {
        var all = items(prepared: 0, waiting: 1000)
        var offers = 0
        for tick in 1...4000 where all.contains(where: { $0.state != .sent }) {
            let now = Double(tick) / 5
            for _ in 0..<5 { if let i = all.firstIndex(where: { $0.state == .picked }) { all[i].state = .prepared } }
            if let i = all.firstIndex(where: { $0.state == .offered }) { all[i].state = .sent }
            let s = OfferPlanner.Situation(items: all, isWaitingForApproval: false, pcAsks: false, offersMade: offers, firstPreparedAt: start + 0.2, preparedPerSecond: 25, stuck: [], now: start + now)
            if let offered = planner.next(s) {
                offers += 1
                for item in offered { all[all.firstIndex { $0.id == item.id }!].state = .offered; all[all.firstIndex { $0.id == item.id }!].offerID = "o" }
            }
        }
        #expect(all.allSatisfy { $0.state == .sent })
        #expect((2...6).contains(offers))
    }
}
