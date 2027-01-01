import Foundation
import Testing
@testable import LocalFlowCore

@Suite struct NamesTests {
    @Test func suggestedNameGetsExtension() {
        let loaded = URL(filePath: "/tmp/x/IMG_0412.HEIC")
        #expect(Names.fileName(suggested: "IMG_0412", loaded: loaded, index: 3) == "IMG_0412.HEIC")
        #expect(Names.fileName(suggested: "IMG_0412.heic", loaded: loaded, index: 3) == "IMG_0412.heic")
        #expect(Names.fileName(suggested: "Trip 1.5", loaded: loaded, index: 3) == "Trip 1.5.HEIC")
        #expect(Names.fileName(suggested: "Trip/a.jpg", loaded: URL(filePath: "/tmp/a.jpg"), index: 0) == "Trip/a.jpg")
    }

    @Test func noSuggestionIsNumbered() {
        #expect(Names.fileName(suggested: nil, loaded: URL(filePath: "/tmp/1234.MOV"), index: 3) == "IMG_0004.MOV")
        #expect(Names.fileName(suggested: "", loaded: URL(filePath: "/tmp/1234"), index: 0) == "IMG_0001")
    }

    /// Whatever calendar and digits the phone is set to.
    @Test func monthsStayInOrder() {
        let egypt = TimeZone(identifier: "Africa/Cairo")!
        #expect(Names.month(of: Date(timeIntervalSince1970: 1_798_750_800), in: egypt) == "2026/12") // 31 December, 23:00 there
        #expect(Names.month(of: Date(timeIntervalSince1970: 1_798_754_400), in: egypt) == "2027/01")
        #expect(Names.month(of: Date(timeIntervalSince1970: 1_798_754_400), in: .gmt) == "2026/12")
    }

    @Test func twinsGetDistinctNames() {
        let out = Names.uniqueInOffer(["a.jpg", "a.jpg", "A.JPG", "a (2).jpg", "b", "b", "d/a.jpg"])
        #expect(out == ["a.jpg", "a (2).jpg", "A (3).JPG", "a (2) (2).jpg", "b", "b (2)", "d/a.jpg"])
        #expect(Set(out.map { $0.lowercased() }).count == out.count)
    }
}
