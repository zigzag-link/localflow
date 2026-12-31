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
        #expect(text(SendText.headline(done), "ar") == "تم إرسال كل الملفات")
        done.sent = 998; done.failed = 2
        #expect(text(SendText.headline(done), "en") == "998 of 1,000 sent") // never "all"
    }

    @Test func detail() {
        #expect(text(SendText.detail(running, pc: "PC"), "en") == "Getting the rest ready")
        var p = running; p.hasSlowItems = true
        #expect(text(SendText.detail(p, pc: "PC"), "en")?.contains("iCloud") == true)
        p.phase = .waitingForApproval
        #expect(text(SendText.detail(p, pc: "PC"), "ar") == "اقبل الملفات على الكمبيوتر PC للمتابعة")
        p.phase = .sending; p.prepared = 1000; p.hasSlowItems = false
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

    @Test func photoTypes() {
        #expect(PhotoPickerLoader.type(of: ["com.apple.live-photo-bundle", "public.heic", "public.jpeg"]) == "public.heic")
        #expect(PhotoPickerLoader.type(of: ["com.apple.quicktime-movie"]) == "com.apple.quicktime-movie")
        #expect(PhotoPickerLoader.type(of: ["public.plain-text"]) == nil)
    }
}
