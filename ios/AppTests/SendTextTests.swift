import Foundation
import LocalFlowCore
import Testing
@testable import LocalFlow

@Suite struct SendTextTests {
    private func text(_ resource: LocalizedStringResource?, _ language: String) -> String? {
        guard var resource else { return nil }
        resource.locale = Locale(identifier: language)
        // Foundation isolates the inserted text, so that a Latin name does not disturb an Arabic line
        return String(localized: resource).filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
    }

    private var running: SendProgress {
        var p = SendProgress(); p.phase = .sending; p.total = 1000; p.prepared = 640; p.sent = 212; return p
    }

    @Test func headline() {
        #expect(text(SendText.headline(running), "en") == "212 of 1,000 sent")
        #expect(text(SendText.headline(running), "ar")?.hasPrefix("تم إرسال") == true)
        var stopped = running; stopped.phase = .stopped(.byPerson)
        #expect(text(SendText.headline(stopped), "en") == "Stopped. 212 of 1,000 sent")
        var done = running; done.phase = .finished; done.sent = 1000
        #expect(text(SendText.headline(done), "en") == "All 1,000 files are on the computer")
        #expect(text(SendText.headline(done), "ar")?.hasPrefix("وصلت كل الملفات") == true)
        done.sent = 998; done.failed = 2
        #expect(text(SendText.headline(done), "en") == "998 of 1,000 sent") // never "all"
    }

    @Test func detail() {
        #expect(SendText.detail(running, pc: "PC") == nil)
        var p = running; p.sent = 850; p.prepared = 862; p.late = 138
        #expect(text(SendText.detail(p, pc: "PC"), "en") == "The last 138 are being downloaded from iCloud")
        p.isPhoneFull = true
        #expect(text(SendText.detail(p, pc: "PC"), "en")?.contains("full") == true)
        p.isPhoneFull = false
        p.phase = .waitingForApproval
        #expect(text(SendText.detail(p, pc: "PC"), "ar") == "اقبل الملفات على الكمبيوتر PC للمتابعة")
        p.phase = .sending; p.prepared = 1000; p.late = 0
        #expect(SendText.detail(p, pc: "PC") == nil)
    }

    @Test func arabicCounts() {
        func files(_ n: Int) -> String? { text("\(n) files", "ar") }
        #expect(files(1) == "ملف واحد")
        #expect(files(2) == "ملفان")
        #expect(files(3)?.hasSuffix("ملفات") == true)
        #expect(files(11)?.hasSuffix("ملفًا") == true)
        #expect(files(100)?.hasSuffix("ملف") == true)
    }

    @Test func sizeOnlyWhenAllAreKnown() {
        let known = SendItem(batch: UUID(), size: 5), unknown = SendItem(batch: UUID())
        #expect(HomeContent.size([known, known]) == 10)
        #expect(HomeContent.size([known, unknown]) == nil)
        #expect(HomeContent.size([]) == nil)
    }

    @Test func photoTypes() {
        #expect(PhotoPickerLoader.type(of: ["com.apple.live-photo-bundle", "public.heic", "public.jpeg"]) == "public.heic")
        #expect(PhotoPickerLoader.type(of: ["com.apple.quicktime-movie"]) == "com.apple.quicktime-movie")
        #expect(PhotoPickerLoader.type(of: ["public.plain-text"]) == nil)
    }
}
