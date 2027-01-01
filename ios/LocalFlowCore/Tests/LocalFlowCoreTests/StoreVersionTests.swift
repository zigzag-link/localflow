import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct StoreVersionTests {
    private struct Store: HTTPTransport {
        let text: String
        var status = 200
        func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Int64) -> Void)?) async throws -> (Data, HTTPURLResponse) {
            #expect(request.url?.absoluteString == "https://itunes.apple.com/lookup?bundleId=com.zigzag.localflow")
            return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        func download(_ request: URLRequest, to file: URL, check: @escaping @Sendable (HTTPURLResponse) throws -> Void, progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse { throw NotScripted() }
    }

    private func ask(_ text: String, status: Int = 200) async throws -> StoreVersion? { try await StoreVersion.newest(of: "com.zigzag.localflow", transport: Store(text: text, status: status)) }

    @Test func theAnswerOfTheStore() async throws {
        let found = try await ask(#"{"resultCount":1,"results":[{"version":"1.2","trackId":123456,"trackName":"LocalFlow","price":0.0}]}"#)
        #expect(found == StoreVersion(version: "1.2", appID: 123456))
        #expect(found?.page.absoluteString == "https://apps.apple.com/app/id123456")
        #expect(try await ask(#"{"resultCount":0,"results":[]}"#) == nil)
        await #expect(throws: (any Error).self) { try await ask("<html>", status: 200) }
        await #expect(throws: (any Error).self) { try await ask("{\"results\":[]}", status: 503) }
    }

    @Test(arguments: [("1.1", "1.0", true), ("1.10", "1.9", true), ("2.0", "1.9.9", true), ("1.0.1", "1.0", true), ("1.1", "1.1", false), ("1.1.0", "1.1", false), ("1.0", "1.1", false), ("1.9", "1.10", false)])
    func whichIsNewer(_ store: String, _ here: String, _ isNewer: Bool) { #expect(StoreVersion(version: store, appID: 1).isNewer(than: here) == isNewer) }
}
