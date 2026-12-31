import Foundation
import LocalFlowCore
import Network

/// Throwaway requests for the lab. The app's own client gets these in the next milestone.
struct LabPC: Sendable {
    let address: PCAddress
    let token: String

    struct OfferFile: Encodable { var name: String; var size: Int }
    struct Failed: Error { var text: String }

    static func current() -> LabPC? {
        guard let pairing = PairingStore(folder: SharedPaths.container).load(), let token = Keychain.token() else { return nil }
        return LabPC(address: pairing.address, token: token)
    }

    /// Offers the files and waits until the person at the computer accepts.
    func offer(_ files: [OfferFile]) async throws -> String {
        struct Answer: Decodable { var offerId: String?; var status: String }
        var request = request("/api/offer", [:])
        request.httpBody = try JSONEncoder().encode(["files": files])
        let first = try await answer(Answer.self, to: request)
        guard let id = first.offerId else { throw Failed(text: "no offer id") }
        var status = first.status
        for _ in 0..<180 where status == "pending" {
            try await Task.sleep(for: .milliseconds(700))
            var ask = self.request("/api/offer/status", ["id": id])
            ask.httpMethod = "GET"
            status = try await answer(Answer.self, to: ask).status
        }
        guard status == "accepted" else { throw Failed(text: "offer \(status)") }
        return id
    }

    func upload(offer: String, name: String, row: Int) -> URLRequest {
        request("/api/upload", ["offer": offer, "name": name, "offset": "0", "n": String(row)])
    }

    private func request(_ path: String, _ query: [String: String]) -> URLRequest {
        var parts = URLComponents(url: address.baseURL, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "x-lf-token")
        return request
    }

    private func answer<T: Decodable>(_ type: T.Type, to request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failed(text: "HTTP \(status)") }
        return try JSONDecoder().decode(type, from: data)
    }
}

enum LabNetwork {
    static func hello(host: String, session: URLSession) async -> Hello? {
        guard let url = URL(string: "http://\(host):53318/api/hello"),
              let (data, _) = try? await session.data(from: url) else { return nil }
        return try? JSONDecoder().decode(Hello.self, from: data)
    }

    /// The phone's own Wi-Fi address.
    static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: entry.ifa_name) == "en0" else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }

    /// Asks every address of the phone's /24, 32 at a time. Returns the last part of the ones that answered.
    static func sweep() async -> [String] {
        guard let own = wifiAddress() else { return ["no Wi-Fi address"] }
        let network = own.split(separator: ".").dropLast().joined(separator: ".")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 0.8
        let session = URLSession(configuration: configuration)
        return await withTaskGroup(of: String?.self) { group in
            var found: [String] = []
            var left = Array(1...254)[...]
            func add() {
                guard let n = left.popFirst() else { return }
                group.addTask { await hello(host: "\(network).\(n)", session: session).map { "\($0.name.isEmpty ? "?" : "PC") v\($0.version)" } }
            }
            for _ in 0..<32 { add() }
            for await answer in group {
                if let answer { found.append(answer) }
                add()
            }
            return found
        }
    }

    /// Browses for 5 seconds, then tries to connect to what it found.
    static func bonjour() async -> String {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_localflow._tcp", domain: nil), using: .tcp)
        let state = Box("no state")
        browser.stateUpdateHandler = { state.value = "\($0)" }
        browser.start(queue: .global())
        try? await Task.sleep(for: .seconds(5))
        let results = browser.browseResults
        browser.cancel()
        if results.isEmpty { return "found 0 (browser: \(state.value))" }
        var lines: [String] = []
        for result in results {
            var hasID = false
            if case .bonjour(let record) = result.metadata { hasID = record["id"] != nil }
            lines.append("found, id in TXT: \(hasID), connect: \(await connect(result.endpoint))")
        }
        return lines.joined(separator: " | ")
    }

    private static func connect(_ endpoint: NWEndpoint) async -> String {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let state = Box("no answer")
        let started = Date()
        connection.stateUpdateHandler = { new in
            switch new {
            case .ready:
                var kind = "?"
                if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint {
                    switch host {
                    case .ipv4: kind = "IPv4 port \(port)"
                    case .ipv6: kind = "IPv6 port \(port)"
                    default: kind = "name port \(port)"
                    }
                }
                state.value = "READY \(kind) in \(seconds(since: started))"
            case .waiting(let error): state.value = "waiting: \(error)"
            case .failed(let error): state.value = "failed: \(error)"
            default: break
            }
        }
        connection.start(queue: .global())
        for _ in 0..<50 where !state.value.hasPrefix("READY") { try? await Task.sleep(for: .milliseconds(100)) }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return state.value
    }

    static func seconds(since date: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(date)) }
}

final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String
    init(_ value: String) { stored = value }
    var value: String {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
