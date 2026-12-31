import Foundation

public protocol HTTPTransport: Sendable {
    /// Sends the request, with the file as its body when there is one. `progress` gets the bytes sent so far.
    func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = if let bodyFile {
            try await session.upload(for: request, fromFile: bodyFile, delegate: progress.map(SentBytes.init))
        } else {
            try await session.data(for: request)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

private final class SentBytes: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Int64) -> Void

    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(totalBytesSent)
    }
}
