import Foundation

/// The computer this phone is connected to. The token is kept apart, in the Keychain.
public struct Pairing: Codable, Equatable, Sendable {
    public var pcID, pcName, deviceID, phoneName: String
    public var address: PCAddress

    public init(pcID: String, pcName: String, deviceID: String, phoneName: String, address: PCAddress) {
        self.pcID = pcID
        self.pcName = pcName
        self.deviceID = deviceID
        self.phoneName = phoneName
        self.address = address
    }
}

public struct PairingStore: Sendable {
    private let file: URL

    public init(folder: URL) { file = folder.appending(path: "pairing.json") }

    public func load() -> Pairing? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    public func save(_ pairing: Pairing?) throws {
        guard let pairing else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(pairing).write(to: file, options: .atomic)
    }
}
