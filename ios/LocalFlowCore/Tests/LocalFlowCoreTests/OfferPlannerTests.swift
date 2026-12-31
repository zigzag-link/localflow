import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct OfferPlannerTests {
    private func offers(_ change: (inout OfferPlanner.Situation) -> Void) -> Bool {
        var s = OfferPlanner.Situation()
        change(&s)
        return OfferPlanner().shouldOffer(s)
    }

    @Test func everythingKnownGoesAtOnce() {
        #expect(offers { $0.ready = 1 })
        #expect(offers { $0.ready = 20_000; $0.active = 5000; $0.offersMade = 1; $0.pcAsks = true })
        #expect(!offers { $0.ready = 0 })
        #expect(!offers { $0.ready = 50; $0.isWaitingForApproval = true })
    }

    @Test func firstOfferOfUnknownSizes() {
        #expect(!offers { $0.ready = 19; $0.toCome = 900; $0.waited = 1 })
        #expect(offers { $0.ready = 20; $0.toCome = 900; $0.waited = 1 })
        #expect(offers { $0.ready = 3; $0.toCome = 900; $0.waited = 2 })
    }

    @Test func quickPreparationWaitsForEverything() {
        #expect(!offers { $0.ready = 50; $0.toCome = 250; $0.waited = 3; $0.measuredPerSecond = 100 })
        #expect(offers { $0.ready = 50; $0.toCome = 950; $0.waited = 3; $0.measuredPerSecond = 25 })
    }

    @Test func laterOffers() {
        #expect(!offers { $0.ready = 50; $0.toCome = 100; $0.active = 9; $0.offersMade = 1 })
        #expect(offers { $0.ready = 50; $0.toCome = 100; $0.active = 8; $0.offersMade = 1 })
    }

    @Test func whenThePCAsksThereAreTwoOffers() {
        #expect(!offers { $0.ready = 500; $0.toCome = 1; $0.offersMade = 1; $0.pcAsks = true })
        #expect(offers { $0.ready = 980; $0.offersMade = 1; $0.pcAsks = true })
    }

    @Test func stragglersAreGatheredUp() {
        #expect(offers { $0.ready = 10; $0.toComeLate = 30; $0.offersMade = 1; $0.pcAsks = true })
        #expect(!offers { $0.ready = 10; $0.toComeLate = 30; $0.offersMade = 2; $0.pcAsks = true })
        #expect(offers { $0.ready = 50; $0.toComeLate = 30; $0.offersMade = 2; $0.pcAsks = true })
        #expect(offers { $0.ready = 1; $0.toComeLate = 30; $0.offersMade = 2 })
    }

    /// Nothing more fits on the phone: waiting for the rest would be waiting for ever.
    @Test func aFullPhoneDoesNotWait() {
        #expect(offers { $0.ready = 10; $0.toCome = 900; $0.offersMade = 1; $0.pcAsks = true; $0.isHeld = true })
        #expect(!offers { $0.ready = 10; $0.toCome = 900; $0.offersMade = 1; $0.active = 9; $0.isHeld = true })
    }
}
