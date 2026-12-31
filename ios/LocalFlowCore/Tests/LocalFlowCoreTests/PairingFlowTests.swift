import Foundation
import Testing
@testable import LocalFlowCore

/// A PC that answers from a script.
private actor ScriptedPC: PCLink {
    var statuses: [Result<PairStatus, PCError>]
    var requestError: PCError?
    private(set) var asked = 0

    init(_ statuses: [Result<PairStatus, PCError>], requestError: PCError? = nil) {
        self.statuses = statuses
        self.requestError = requestError
    }

    func hello() async throws -> Hello { Hello(app: "localflow", id: "a1", name: "DESKTOP-ONE", version: "1.5.1", caps: nil) }
    func me() async throws -> String { "DESKTOP-ONE" }
    func requestPairing(code: String, name: String) async throws -> String {
        if let requestError { throw requestError }
        return "r1"
    }
    func pairingStatus(requestID: String) async throws -> PairStatus {
        asked += 1
        return try (statuses.count > 1 ? statuses.removeFirst() : statuses[0]).get()
    }
}

@Suite struct PairingFlowTests {
    let approved = PairStatus.approved(token: "t", deviceID: "d1", pcName: "DESKTOP-ONE", pcID: "a1")

    private func run(_ pc: ScriptedPC) async -> PairingResult {
        await PairingFlow(link: pc, pause: {}).run(code: "123456", phoneName: "iPhone")
    }

    @Test func waitsUntilApproved() async {
        let pc = ScriptedPC([.success(.pending), .success(.pending), .success(approved)])
        #expect(await run(pc) == .paired(token: "t", deviceID: "d1", pcName: "DESKTOP-ONE", pcID: "a1"))
        #expect(await pc.asked == 3)
    }

    @Test func oneLostAnswerDoesNotEndIt() async {
        let pc = ScriptedPC([.failure(.unreachable), .success(approved)])
        #expect(await run(pc) == .paired(token: "t", deviceID: "d1", pcName: "DESKTOP-ONE", pcID: "a1"))
    }

    @Test func givesUpAfterFiveLostAnswersInARow() async {
        let pc = ScriptedPC([.failure(.unreachable)])
        #expect(await run(pc) == .failed(.unreachable))
        #expect(await pc.asked == 5)
    }

    @Test func declinedAndExpired() async {
        #expect(await run(ScriptedPC([.success(.denied)])) == .failed(.declined))
        #expect(await run(ScriptedPC([.success(.expired)])) == .failed(.expired))
        #expect(await run(ScriptedPC([.failure(.notFound)])) == .failed(.expired))
    }

    @Test func neverAnsweredExpires() async {
        let pc = ScriptedPC([.success(.pending)])
        #expect(await run(pc) == .failed(.expired))
        #expect(await pc.asked == 180)
    }

    @Test func requestErrors() async {
        #expect(await run(ScriptedPC([], requestError: .wrongCode)) == .failed(.wrongCode))
        #expect(await run(ScriptedPC([], requestError: .tooManyAttempts)) == .failed(.tooManyAttempts))
        #expect(await run(ScriptedPC([], requestError: .notLocalFlow)) == .failed(.unreachable))
    }
}

@Suite struct ManualAddressTests {
    @Test func readsWhatAPersonTypes() {
        let pc = PCAddress(host: "192.168.1.5", port: 53318)
        #expect(PCAddress(typed: "192.168.1.5") == pc)
        #expect(PCAddress(typed: " http://192.168.1.5:53318/ ") == pc)
        #expect(PCAddress(typed: "192.168.1.5:53320")?.port == 53320)
        #expect(PCAddress(typed: "١٩٢.١٦٨.١.٥") == pc) // Arabic keyboard digits
        #expect(PCAddress(typed: "example.com") == nil)
        #expect(PCAddress(typed: "8.8.8.8") == nil)
        #expect(PCAddress(typed: "") == nil)
    }

    @Test func codeFromTypedDigits() {
        #expect(PairingFlow.code(typed: "042 917") == "042917")
        #expect(PairingFlow.code(typed: "٠٤٢٩١٧") == "042917")
        #expect(PairingFlow.code(typed: "04291") == nil)
        #expect(PairingFlow.code(typed: "0429171") == nil)
        #expect(PairingFlow.code(typed: "abcdef") == nil)
    }
}
