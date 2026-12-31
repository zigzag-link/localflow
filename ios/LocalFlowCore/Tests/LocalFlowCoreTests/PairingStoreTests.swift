import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct PairingStoreTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "pairing-\(UUID().uuidString)")
    let pairing = Pairing(pcID: "a1", pcName: "DESKTOP-ONE", deviceID: "d1", phoneName: "iPhone", address: PCAddress(host: "192.168.1.5", port: 53318))

    @Test func roundTrip() throws {
        let store = PairingStore(folder: folder)
        #expect(store.load() == nil)
        try store.save(pairing)
        #expect(PairingStore(folder: folder).load() == pairing)
    }

    @Test func savingNilRemovesTheFile() throws {
        let store = PairingStore(folder: folder)
        try store.save(pairing)
        try store.save(nil)
        #expect(store.load() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
        try store.save(nil) // nothing to remove is not an error
    }

    @Test func damagedFileCountsAsNotPaired() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: folder.appending(path: "pairing.json"))
        #expect(PairingStore(folder: folder).load() == nil)
    }
}
