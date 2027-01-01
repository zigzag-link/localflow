import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct AddressFinderTests {
    private actor Asked {
        var all: [PCAddress] = []
        var now = 0, most = 0
        func begin(_ address: PCAddress) { all.append(address); now += 1; most = max(most, now) }
        func end() { now -= 1 }
    }
    private let asked = Asked()
    private let home = LocalNetwork("192.168.1.20", mask: "255.255.255.0")!

    private func finder(_ there: [PCAddress: String]) -> AddressFinder {
        AddressFinder { [asked] address in
            await asked.begin(address)
            try? await Task.sleep(for: .milliseconds(2))
            await asked.end()
            return there[address]
        }
    }

    @Test func itIsFoundByItsID() async {
        let there = [PCAddress(host: "192.168.1.7", port: 53318): "another", PCAddress(host: "192.168.1.201", port: 53318): "pc"]
        let found = await finder(there).find("pc", before: PCAddress(host: "192.168.1.5", port: 53318), in: [home])
        #expect(found == PCAddress(host: "192.168.1.201", port: 53318))
        #expect(await asked.most <= 64)
    }

    @Test func anotherComputerIsNotTaken() async {
        let there = [PCAddress(host: "192.168.1.7", port: 53318): "another"]
        #expect(await finder(there).find("pc", before: PCAddress(host: "192.168.1.5", port: 53318), in: [home]) == nil)
        let all = await asked.all
        #expect(all.count == 253 && Set(all).count == 253) // everyone once, without the phone itself
    }

    /// The usual port was taken when the computer app was started before.
    @Test func theUsualPortIsTriedToo() async {
        let there = [PCAddress(host: "192.168.1.5", port: 53318): "pc"]
        #expect(await finder(there).find("pc", before: PCAddress(host: "192.168.1.5", port: 61000), in: [home])?.port == 53318)
        #expect(await finder(there).find("pc", before: PCAddress(host: "192.168.1.5", port: 61000), in: []) == nil)
    }

    @Test func networks() {
        #expect(LocalNetwork("172.20.10.1", mask: "255.255.255.240")!.others == (2...14).map { "172.20.10.\($0)" }) // the iPhone's hotspot
        let large = LocalNetwork("10.0.5.9", mask: "255.255.0.0")!.others
        #expect(large.count == 253 && large.allSatisfy { $0.hasPrefix("10.0.5.") })
        #expect(LocalNetwork("10.0.5.9", mask: "255.255.255.255")!.others.isEmpty)
        #expect(["10.1.1.1", "172.16.0.1", "172.31.0.1", "192.168.0.1"].allSatisfy { LocalNetwork($0, mask: "255.255.255.0")!.isPrivate })
        #expect(["8.8.8.8", "172.15.0.1", "172.32.0.1", "169.254.1.1", "127.0.0.1"].allSatisfy { !LocalNetwork($0, mask: "255.255.255.0")!.isPrivate })
        for network in LocalNetwork.own() { #expect(network.isPrivate) }
    }
}

#if os(macOS)
@Suite struct AddressFinderContract {
    @Test(.timeLimit(.minutes(1))) func theRealComputerIsFound() async throws {
        let pc = try await PC.start()
        let client = try await pc.pairedClient().client
        let id = try await client.hello().id
        let here = LocalNetwork("127.0.0.2", mask: "255.255.255.252")! // 127.0.0.1 is the only other one there
        #expect(await AddressFinder().find(id, before: client.address, in: [here]) == PCAddress(host: "127.0.0.1", port: client.address.port))
        #expect(await AddressFinder().find("someone else", before: client.address, in: [here]) == nil)
    }
}
#endif
