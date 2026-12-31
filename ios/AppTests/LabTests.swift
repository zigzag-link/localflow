import Foundation
import Testing
@testable import LocalFlow

/// The lab decides how sending is built, so its arithmetic has to be right.
@MainActor @Test func lockTestSummary() {
    let start = Date(timeIntervalSince1970: 1000)
    func event(_ kind: String, _ seconds: Double, n: Int? = nil, status: Int? = nil, text: String? = nil) -> LabEvent {
        LabEvent(test: "T3a", kind: kind, n: n, status: status, text: text, at: start + seconds)
    }
    let text = LabModel.summary([
        event("offer", 0, n: 4, text: "4 x 20000 KB"), event("queued", 1, n: 4), event("done", 5, n: 0, status: 200),
        event("background", 10), event("locked", 12), event("done", 20, n: 1, status: 200), event("done", 45, n: 2, status: 200),
        event("done", 50, n: 3, text: "NSURLErrorDomain -1001"), event("active", 130),
    ])
    #expect(text == "4 x 20000 KB; ok 3 of 4; while away 2; last ok at 35 s; longest gap 25 s; locked at 2 s; back at 120 s; queued 4 at -9 s; woken 0x; expired at -; NSURLErrorDomain -1001 x1")
    #expect(LabModel.summary([]) == "not run")
}
