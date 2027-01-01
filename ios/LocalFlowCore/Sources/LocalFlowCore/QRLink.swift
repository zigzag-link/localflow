import Foundation

public struct PCAddress: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// Only ever built from a checked IPv4 literal, so the string is always a valid URL.
    public var baseURL: URL { URL(string: "http://\(host):\(port)")! }
}

/// The link inside the QR code the PC shows: http://<ip>:<port>/?c=<code>
public struct QRLink: Equatable, Sendable {
    public let address: PCAddress
    public let code: String?

    public init?(_ text: String) {
        guard let parts = URLComponents(string: text), parts.scheme == "http", parts.path == "/",
              let host = parts.host, Self.isLocalIPv4(host), let port = parts.port, (1...65535).contains(port)
        else { return nil }
        address = PCAddress(host: host, port: port)
        let value = parts.queryItems?.first { $0.name == "c" }?.value ?? ""
        code = value.utf8.count == 6 && value.utf8.allSatisfy { (48...57).contains($0) } ? value : nil
    }

    static func isLocalIPv4(_ host: String) -> Bool {
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        let n = fields.compactMap { UInt8($0) }
        guard fields.count == 4, n.map(String.init) == fields.map(String.init) else { return false } // 010 is 8 to some readers
        return n[0] == 10 || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 192 && n[1] == 168) || (n[0] == 169 && n[1] == 254)
    }
}
