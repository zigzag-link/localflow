#if os(macOS)
import Foundation
import Testing
@testable import LocalFlowCore

/// The protocol as the PC really speaks it. CI runs these against src/ and against the published v1.5.1.
@Suite struct PairingContract {
    @Test func helloSaysLocalFlow() async throws {
        let pc = try await PC.start()
        let hello = try await pc.client().hello()
        #expect(hello.app == "localflow")
        #expect(hello.name == "DESKTOP-ONE")
        #expect(!hello.id.isEmpty)
    }

    @Test func wrongCodeIs403ThenTooManyAttempts() async throws {
        let pc = try await PC.start()
        let wrong = pc.code == "000000" ? "000001" : "000000"
        for _ in 1...5 {
            await #expect(throws: PCError.wrongCode) { try await pc.client().requestPairing(code: wrong, name: "iPhone") }
        }
        await #expect(throws: PCError.tooManyAttempts) { try await pc.client().requestPairing(code: pc.code, name: "iPhone") }
    }

    @Test func pairWaitsThenIsApproved() async throws {
        let pc = try await PC.start()
        let id = try await pc.client().requestPairing(code: pc.code, name: "iPhone")
        #expect(try await pc.client().pairingStatus(requestID: id) == .pending)
        try await pc.command("pairs", "\"answer\":true")
        guard case .approved(let token, let deviceID, let pcName, let pcID) = try await pc.settledPairing(id) else {
            Issue.record("not approved"); return
        }
        #expect(token.count == 48)
        #expect(!deviceID.isEmpty)
        #expect(pcName == "DESKTOP-ONE")
        #expect(try await pc.client().hello().id == pcID)
        #expect(try await pc.client(token: token).me() == "DESKTOP-ONE")
    }

    @Test func pairDenied() async throws {
        let pc = try await PC.start()
        try await pc.command("pairs", "\"answer\":false")
        let id = try await pc.client().requestPairing(code: pc.code, name: "iPhone")
        #expect(try await pc.settledPairing(id) == .denied)
    }

    @Test func unknownPairRequestIsNotFound() async throws {
        let pc = try await PC.start()
        await #expect(throws: PCError.notFound) { try await pc.client().pairingStatus(requestID: "nope") }
    }

    @Test func badTokenIsUnauthorized() async throws {
        let pc = try await PC.start()
        await #expect(throws: PCError.unauthorized) { try await pc.client(token: "x").me() }
    }

    @Test func pairingSurvivesAPCRestart() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient().client
        try await pc.command("restart")
        #expect(try await phone.me() == "DESKTOP-ONE")
    }

    /// Disconnect, then connect again: still one device in the computer's list.
    @Test func comingBackIsTheSameDevice() async throws {
        let pc = try await PC.start()
        let phone = try await pc.pairedClient()
        let id = try await phone.client.hello().id
        let known = [id: KnownPC(token: phone.token, deviceID: phone.deviceID, phoneName: "iPhone")]
        let back = try #require(try await KnownPC.comeBack(to: pc.address, known: known) { pc.client(token: $0) })
        #expect(back.token == phone.token)
        #expect(back.pairing == Pairing(pcID: id, pcName: "DESKTOP-ONE", deviceID: phone.deviceID, phoneName: "iPhone", address: pc.address))
        #expect(try await pc.command("devices").count == 1)
        // another computer: its ID is not known, and the key is not sent to it
        let stranger = try await KnownPC.comeBack(to: pc.address, known: ["other": known[id]!]) { token in
            #expect(token == nil)
            return pc.client(token: token)
        }
        #expect(stranger == nil)
        // no answer to the key: not a reason to become another device
        await #expect(throws: PCError.unreachable) {
            try await KnownPC.comeBack(to: pc.address, known: known) { token in
                token == nil ? pc.client() : PCClient(address: PCAddress(host: "127.0.0.1", port: 9), token: token, transport: URLSessionTransport())
            }
        }
        // trust removed on the computer: pair as new
        try await pc.command("forget", "\"deviceId\":\"\(phone.deviceID)\"")
        let forgotten = try await KnownPC.comeBack(to: pc.address, known: known) { pc.client(token: $0) }
        #expect(forgotten == nil)
    }

    /// The router gave the computer another address: the same client goes on there.
    @Test func theComputerMoved() async throws {
        let pc = try await PC.start()
        let place = PCPlace(PCAddress(host: "127.0.0.1", port: 9))
        let client = PCClient(place: place, token: nil, transport: URLSessionTransport())
        await #expect(throws: PCError.unreachable) { try await client.hello() }
        place.address = pc.address
        #expect(try await client.hello().app == "localflow")
    }

    @Test(.timeLimit(.minutes(1))) func closedPortIsUnreachable() async throws {
        let nobody = PCClient(address: PCAddress(host: "127.0.0.1", port: 9), token: nil, transport: URLSessionTransport())
        await #expect(throws: PCError.unreachable) { try await nobody.hello() }
    }
}
#endif
