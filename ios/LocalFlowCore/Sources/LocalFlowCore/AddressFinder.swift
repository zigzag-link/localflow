import Foundation

/// Looks for the paired computer on the phone's own network, when the router has given it another address.
public struct AddressFinder: Sendable {
    /// The port the computer app takes when it is free.
    static let usualPort = 53318
    private static let atOnce = 64
    /// The id of the LocalFlow at an address. No key is sent.
    private let ask: @Sendable (PCAddress) async -> String?

    init(ask: @escaping @Sendable (PCAddress) async -> String?) { self.ask = ask }

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 3 // most addresses have nobody who answers
        configuration.waitsForConnectivity = false
        let transport = URLSessionTransport(configuration: configuration)
        self.init { try? await PCClient(address: $0, token: nil, transport: transport).hello().id }
    }

    /// The address where the computer with this id is now. nil: it was not found.
    public func find(_ id: String, before: PCAddress, in networks: [LocalNetwork] = LocalNetwork.own()) async -> PCAddress? {
        let hosts = networks.reduce(into: [String]()) { all, network in all += network.others.filter { !all.contains($0) } }
        for port in before.port == Self.usualPort ? [before.port] : [before.port, Self.usualPort] {
            let found = await withTaskGroup(of: PCAddress?.self) { group -> PCAddress? in
                var rest = hosts.map { PCAddress(host: $0, port: port) }[...]
                for address in rest.prefix(Self.atOnce) { group.addTask { await ask(address) == id ? address : nil } }
                rest = rest.dropFirst(Self.atOnce)
                for await found in group {
                    if found != nil || Task.isCancelled { group.cancelAll(); return found }
                    if let address = rest.popFirst() { group.addTask { await ask(address) == id ? address : nil } }
                }
                return nil
            }
            if let found { return found }
        }
        return nil
    }
}

/// A network the phone is in, with its own address there.
public struct LocalNetwork: Sendable, Equatable {
    let address: UInt32
    let mask: UInt32

    init(address: UInt32, mask: UInt32) { self.address = address; self.mask = mask }

    init?(_ address: String, mask: String) {
        guard let address = Self.number(address), let mask = Self.number(mask) else { return nil }
        self.init(address: address, mask: mask)
    }

    /// Everyone else there. Of a large network only the 254 around the phone: the rest would take minutes.
    var others: [String] {
        let mask = mask | 0xFFFF_FF00, first = address & mask, last = first | ~mask
        guard last > first + 1 else { return [] }
        return (first + 1..<last).filter { $0 != address }.map { n in [24, 16, 8, 0].map { String(n >> $0 & 255) }.joined(separator: ".") }
    }

    /// Wi-Fi, a cable, and the phone's own hotspot. Not the mobile network, and not a VPN.
    public static func own() -> [LocalNetwork] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let list else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list) { $0.pointee.ifa_next }.compactMap { place in
            let entry = place.pointee
            guard let address = entry.ifa_addr, let mask = entry.ifa_netmask, address.pointee.sa_family == UInt8(AF_INET) else { return nil }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { return nil }
            func number(_ place: UnsafeMutablePointer<sockaddr>) -> UInt32 { place.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) } }
            let network = LocalNetwork(address: number(address), mask: number(mask))
            return network.isPrivate ? network : nil
        }
    }

    /// 10.…, 172.16.… to 172.31.…, and 192.168.…
    var isPrivate: Bool { address >> 24 == 10 || address >> 20 == 0xAC1 || address >> 16 == 0xC0A8 }

    private static func number(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 ? parts.reduce(0) { $0 << 8 | UInt32($1) } : nil
    }
}
