#if os(macOS)
import Foundation
@testable import LocalFlowCore

/// The PC's real server in a Node process. Its folder comes from LF_ENGINE_DIR, else this repository's src/.
final class PC: @unchecked Sendable { // every use of the pipes happens on `queue`
    struct Reply: Decodable, Sendable {
        struct File: Decodable, Sendable, Hashable { var name: String; var size: Int64; var sha256: String }
        var ok: Bool?
        var error: String?
        var port: Int?
        var code: String?
        var downloads: String?
        var count: Int?
        var files: [File]?
    }
    struct Failed: Error { var message: String }

    let address: PCAddress
    let code: String
    let downloads: URL
    private let process: Process
    private let input: FileHandle
    private let output: FileHandle
    private let queue = DispatchQueue(label: "pc-harness")
    private var buffer = Data()

    static func start() async throws -> PC {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global().async { done.resume(with: Result { try PC() }) }
        }
    }

    private init() throws {
        let here = URL(filePath: #filePath).deletingLastPathComponent()
        let repository = here.appending(path: "../../../..").standardizedFileURL
        let engine = ProcessInfo.processInfo.environment["LF_ENGINE_DIR"] ?? repository.appending(path: "src").path
        let toPC = Pipe(), fromPC = Pipe()
        process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["node", here.appending(path: "pc-harness.js").path, engine]
        process.standardInput = toPC
        process.standardOutput = fromPC
        input = toPC.fileHandleForWriting
        output = fromPC.fileHandleForReading
        try process.run()
        var early = Data()
        let hello = try Self.readReply(from: output, buffer: &early)
        guard let port = hello.port, let code = hello.code, let downloads = hello.downloads else {
            throw Failed(message: hello.error ?? "the harness did not start")
        }
        address = PCAddress(host: "127.0.0.1", port: port)
        self.code = code
        self.downloads = URL(filePath: downloads)
        buffer = early
    }

    deinit { try? input.close() } // the harness ends, and removes its folder, when stdin closes

    @discardableResult
    func command(_ name: String, _ arguments: String = "") async throws -> Reply {
        let line = "{\"cmd\":\"\(name)\"\(arguments.isEmpty ? "" : ",")\(arguments)}\n"
        let reply = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Reply, Error>) in
            queue.async {
                done.resume(with: Result {
                    try self.input.write(contentsOf: Data(line.utf8))
                    return try Self.readReply(from: self.output, buffer: &self.buffer)
                })
            }
        }
        if reply.ok != true { throw Failed(message: reply.error ?? "no answer") }
        return reply
    }

    private static func readReply(from output: FileHandle, buffer: inout Data) throws -> Reply {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<end])
                buffer = Data(buffer[(end + 1)...])
                return try JSONDecoder().decode(Reply.self, from: line)
            }
            let more = output.availableData
            if more.isEmpty { throw Failed(message: "the harness ended") }
            buffer.append(more)
        }
    }

    func client(token: String? = nil) -> PCClient { PCClient(address: address, token: token, transport: URLSessionTransport()) }

    /// Pairs a phone and returns a client that is signed in, with its device id.
    func pairedClient(name: String = "iPhone") async throws -> (client: PCClient, deviceID: String, token: String) {
        try await command("pairs", "\"answer\":true")
        let code = try await command("code").code ?? ""
        let id = try await client().requestPairing(code: code, name: name)
        guard case .approved(let token, let deviceID, _, _) = try await settledPairing(id) else { throw Failed(message: "not approved") }
        return (client(token: token), deviceID, token)
    }

    func settledPairing(_ id: String) async throws -> PairStatus {
        for _ in 0..<100 {
            let status = try await client().pairingStatus(requestID: id)
            if status != .pending { return status }
            try await Task.sleep(for: .milliseconds(50))
        }
        return .pending
    }
}
#endif
