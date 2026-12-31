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

    /// What it says to each answer of the computer, in order.
    private func answers(_ steps: [(isOnline: Bool, progress: SendProgress)]) -> [Bool] {
        var back = ComeBack()
        return steps.map { back.goesOn(isOnline: $0.isOnline, $0.progress) }
    }

    /// First it answers, and still the files do not get through: that is not a comeback.
    @Test func goesOnOnceAfterTheComputerWasAway() {
        let lost = progress(.stopped(.unreachable))
        #expect(answers([(true, lost), (false, lost), (true, lost), (true, lost)]) == [false, false, true, false])
    }

    /// Uploads that the computer cannot write fail while it answers everything else.
    @Test func promisesNothingWhenTheComputerWasNeverAway() {
        let lost = progress(.stopped(.unreachable))
        var back = ComeBack()
        _ = back.goesOn(isOnline: true, lost)
        #expect(!back.isDue(lost))
        _ = back.goesOn(isOnline: false, lost)
        #expect(back.isDue(lost) && !back.isDue(progress(.stopped(.byPerson))))
    }

    /// The upload gives up a little later than the computer answers again.
    @Test func waitsForTheUploadToGiveUp() {
        let trying = progress(.reconnecting)
        #expect(answers([(false, trying), (true, trying), (true, progress(.stopped(.unreachable)))]) == [false, false, true])
    }

    @Test(arguments: [StopReason.byPerson, .declined, .noAnswer, .noSpace, .relaunched])
    func otherStopsStay(_ reason: StopReason) {
        let stopped = progress(.stopped(reason))
        #expect(answers([(false, stopped), (true, stopped)]) == [false, false])
    }

    @Test func nothingLeftNothingToDo() {
        let over = progress(.stopped(.unreachable), sent: 3)
        #expect(answers([(false, over), (true, over)]) == [false, false])
    }
}
