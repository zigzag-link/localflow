import Foundation
import LocalFlowCore
import Testing
@testable import LocalFlow

@Suite struct LookTests {
    /// WCAG's contrast between two colours.
    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ hex: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double {
                let c = Double(hex >> shift & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test(arguments: Look.allCases)
    func everyColorCanBeRead(_ look: Look) {
        let p = look.palette
        for ground in [p.deep, p.main, p.bright, p.fill, p.fillEnd] { #expect(contrast(0xFFFFFF, ground) >= 4.5) }
        #expect(contrast(p.main, p.soft) >= 4.5)
        #expect(contrast(p.accent, p.softDark) >= 4.5)
        #expect(contrast(p.accent, 0x121A30) >= 4.5) // the dark surface
    }

    @Test func everyNameIsInArabic() {
        for name in Look.allCases.map(\.name) + Appearance.allCases.map(\.name) {
            var arabic = name
            arabic.locale = Locale(identifier: "ar")
            #expect(String(localized: arabic).unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }, "\(name.key)")
        }
    }

    @Test func aHundredPercentOnlyWhenAllArrived() {
        var p = SendProgress(); p.phase = .sending; p.total = 1000; p.sent = 219
        #expect(p.percent == 0.21)
        p.bytesTotal = 500; p.bytesSent = 500 // the last receipt is still missing
        #expect(p.percent == 0.99)
        p.phase = .stopped(.unreachable)
        #expect(p.percent == 0.99)
        p.phase = .finished
        #expect(p.percent == nil) // the words say it
        #expect(SendProgress().percent == nil)
        p.phase = .stopped(.byPerson); p.sent = 1000 // stopped, but everything had arrived
        #expect(p.percent == nil)
    }

    /// Photos that were not ready when the app closed have no size.
    @Test func filesThatDoNotComeDoNotLookSent() {
        var p = SendProgress(); p.phase = .stopped(.relaunched); p.total = 600; p.sent = 212; p.needsReselect = 388
        p.bytesTotal = 500; p.bytesSent = 500
        #expect(p.percent == 0.35)
    }
}
