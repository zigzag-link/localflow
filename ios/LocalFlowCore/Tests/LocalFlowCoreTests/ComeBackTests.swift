import Testing
@testable import LocalFlowCore

@Suite struct ComeBackTests {
    private func progress(_ phase: SendProgress.Phase, sent: Int = 1) -> SendProgress {
        var p = SendProgress()
        p.phase = phase
        p.total = 3
        p.sent = sent
        return p
    }

    @Test func goesOnOnceAfterTheComputerWasAway() {
        var back = ComeBack()
        let lost = progress(.stopped(.unreachable))
        #expect(!back.goesOn(isOnline: true, lost)) // it answers, and still the files do not get through
        #expect(!back.goesOn(isOnline: false, lost))
        #expect(back.goesOn(isOnline: true, lost))
        #expect(!back.goesOn(isOnline: true, lost))
    }

    /// The upload gives up a little later than the computer answers again.
    @Test func waitsForTheUploadToGiveUp() {
        var back = ComeBack()
        #expect(!back.goesOn(isOnline: false, progress(.reconnecting)))
        #expect(!back.goesOn(isOnline: true, progress(.reconnecting)))
        #expect(back.goesOn(isOnline: true, progress(.stopped(.unreachable))))
    }

    @Test(arguments: [StopReason.byPerson, .declined, .noAnswer, .noSpace, .relaunched])
    func otherStopsStay(_ reason: StopReason) {
        var back = ComeBack()
        _ = back.goesOn(isOnline: false, progress(.stopped(reason)))
        #expect(!back.goesOn(isOnline: true, progress(.stopped(reason))))
    }

    @Test func nothingLeftNothingToDo() {
        var back = ComeBack()
        _ = back.goesOn(isOnline: false, progress(.stopped(.unreachable), sent: 3))
        #expect(!back.goesOn(isOnline: true, progress(.stopped(.unreachable), sent: 3)))
    }
}
