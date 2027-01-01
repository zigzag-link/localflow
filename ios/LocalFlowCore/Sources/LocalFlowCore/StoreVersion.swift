import Foundation

/// The version the App Store has now.
public struct StoreVersion: Codable, Sendable, Equatable {
    public let version: String
    let appID: Int

    public init(version: String, appID: Int) { self.version = version; self.appID = appID }

    public var page: URL { URL(string: "https://apps.apple.com/app/id\(appID)")! }

    /// Asks Apple's public list. It gets the name of the app and nothing about the person. nil: the app is not in the store.
    public static func newest(of bundleID: String, transport: any HTTPTransport = URLSessionTransport()) async throws -> StoreVersion? {
        struct Answer: Decodable { struct App: Decodable { let version: String, trackId: Int }; let results: [App] }
        var request = URLRequest(url: URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundleID)")!)
        request.timeoutInterval = 10
        let (data, response) = try await transport.send(request, bodyFile: nil, progress: nil)
        guard response.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Answer.self, from: data).results.first.map { StoreVersion(version: $0.version, appID: $0.trackId) }
    }

    /// 1.10 comes after 1.9, and 1.1.0 is 1.1.
    public func isNewer(than other: String) -> Bool {
        func parts(_ version: String) -> [Int] { version.split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(version), b = parts(other)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
