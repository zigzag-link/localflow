#if os(macOS)
import Foundation
@testable import LocalFlowCore

/// Uploads part of a file over a plain socket: a phone that loses its Wi-Fi in the middle.
final class RawUpload {
    private let socket: Int32

    /// Sends the headers for the whole body and only the first `bytes` of it.
    init(_ request: URLRequest, file: URL, bytes: Int) throws {
        let url = request.url!
        let body = try Data(contentsOf: file)
        var head = "POST \(url.path(percentEncoded: true))?\(url.query(percentEncoded: true) ?? "") HTTP/1.1\r\nHost: \(url.host()!):\(url.port!)\r\nContent-Length: \(body.count)\r\n"
        for (name, value) in request.allHTTPHeaderFields ?? [:] { head += "\(name): \(value)\r\n" }
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(url.port!).bigEndian
        address.sin_addr.s_addr = inet_addr(url.host()!)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw URLError(.cannotConnectToHost) }
        let out = Data((head + "\r\n").utf8) + body.prefix(bytes)
        var sent = 0
        while sent < out.count {
            let n = out[sent...].withUnsafeBytes { send(socket, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { throw URLError(.networkConnectionLost) }
            sent += n
        }
    }

    func cut() { close(socket) }
}
#endif
