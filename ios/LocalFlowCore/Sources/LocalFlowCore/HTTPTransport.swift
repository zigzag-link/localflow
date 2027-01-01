import Foundation

public protocol HTTPTransport: Sendable {
    /// Sends the request, with the file as its body when there is one. `progress` gets the bytes sent so far.
    func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse)

    /// Adds the body of the answer to the end of the file, which must exist. `check` sees the answer before anything is
    /// written: it tells how large the file will be, or ends the download by throwing. `progress` gets the size of the file so far.
    func download(_ request: URLRequest, to file: URL, check: @escaping @Sendable (HTTPURLResponse) throws -> Int64, progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    public func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = if let bodyFile {
            try await session.upload(for: request, fromFile: bodyFile, delegate: progress.map(SentBytes.init))
        } else {
            try await answer(to: request)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    /// Far more than the longest one, the list of the files that wait for this phone.
    private static let longestAnswer = 16_000_000

    /// Someone else at the computer's address could send without end.
    private func answer(to request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.longestAnswer else {
                bytes.task.cancel()
                throw URLError(.dataLengthExceedsMaximum)
            }
            data.append(byte)
        }
        return (data, response)
    }

    public func download(_ request: URLRequest, to file: URL, check: @escaping @Sendable (HTTPURLResponse) throws -> Int64, progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse {
        let task = session.dataTask(with: request), body = Body(file: file, check: check, progress: progress)
        task.delegate = body
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                body.done = done
                task.resume()
            }
        } onCancel: { task.cancel() }
    }
}

/// The computer never sends the app elsewhere. Someone who does would get the key and the photos.
private class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class SentBytes: NoRedirects, @unchecked Sendable {
    private let report: @Sendable (Int64) -> Void

    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(totalBytesSent)
    }
}

/// Writes what arrives straight to the disk: a video can be larger than the memory.
private final class Body: NoRedirects, URLSessionDataDelegate, @unchecked Sendable { // `done` is set before the start; the rest is only used on the session's queue, one call at a time
    private let file: URL
    private let check: @Sendable (HTTPURLResponse) throws -> Int64
    private let progress: (@Sendable (Int64) -> Void)?
    private var handle: FileHandle?
    private var size: Int64 = 0, end: Int64 = 0
    private var problem: (any Error)?
    var done: CheckedContinuation<HTTPURLResponse, any Error>?

    init(file: URL, check: @escaping @Sendable (HTTPURLResponse) throws -> Int64, progress: (@Sendable (Int64) -> Void)?) {
        self.file = file
        self.check = check
        self.progress = progress
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard problem == nil else { return }
        do {
            let handle = try handle ?? open(for: dataTask.response)
            guard size + Int64(data.count) <= end else { throw PCError.changed } // more than it said
            try handle.write(contentsOf: data)
            size += Int64(data.count)
            progress?(size)
        } catch {
            problem = error
            dataTask.cancel()
        }
    }

    private func open(for response: URLResponse?) throws -> FileHandle {
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        end = try check(response)
        let new = try FileHandle(forWritingTo: file)
        handle = new
        size = Int64(try new.seekToEnd())
        return new
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? handle?.close()
        if let error = problem ?? error { done?.resume(throwing: error) } else if let response = task.response as? HTTPURLResponse { done?.resume(returning: response) } else {
            done?.resume(throwing: URLError(.badServerResponse))
        }
        done = nil
    }
}
