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
        #expect(text(SendText.headline(running), "en") == "212 of 1,000 files sent")
        #expect(text(SendText.headline(running), "ar")?.hasPrefix("الملفات المرسلة") == true)
        var stopped = running; stopped.phase = .stopped(.byPerson)
        #expect(text(SendText.headline(stopped), "en") == "Stopped. 212 of 1,000 files sent")
        var done = running; done.phase = .finished; done.sent = 1000
        #expect(text(SendText.headline(done), "en") == "All 1,000 files are on the computer")
        #expect(text(SendText.headline(done), "ar")?.hasPrefix("وصلت كل الملفات") == true)
        done.sent = 998; done.failed = 2
        #expect(text(SendText.headline(done), "en") == "998 of 1,000 files sent") // never "all"
        #expect(text(SendText.chip(done), "en") == "Not sent (2)")
    }

    /// Files taken out on the PC are not there: the person must not read "all" or "done".
    @Test func canceledOnThePCIsNotDone() {
        var p = running; p.phase = .finished; p.total = 7; p.sent = 7
        #expect(text(SendText.chip(p), "en") == "Done")
        p.canceled = 3
        #expect(text(SendText.headline(p), "en") == "7 of 10 files sent")
        #expect(text(SendText.chip(p), "en") == "Not sent (3)")
        p.total = 0; p.sent = 0
        #expect(text(SendText.headline(p), "en") == "0 of 3 files sent")
        p = running; p.phase = .finished; p.total = 600; p.needsReselect = 388
        #expect(text(SendText.chip(p), "en") == "Not sent (388)")
    }

    /// "All files are on the computer" was said of a second computer that had none of them.
    @Test func aSendBelongsToOneComputer() throws {
        let files = FileManager.default, shared = files.temporaryDirectory.appending(path: UUID().uuidString)
        let first = SendModel.folder(for: "pc-a", in: shared)
        for name in ["history.json", "sent-pc-a.txt", "ledger.json", "pc-a/ledger.json"] { try Data("x".utf8).write(to: shared.appending(path: name)) }
        #expect(SendModel.folder(for: "pc-a", in: shared) == first)
        #expect(files.fileExists(atPath: first.appending(path: "ledger.json").path)) // the same computer goes on
        _ = SendModel.folder(for: "pc-b", in: shared)
        #expect(try files.contentsOfDirectory(atPath: shared.path).sorted() == ["history.json", "pc-b", "sent-pc-a.txt"])
    }

    @Test func sizesAreThoseOfTheWindowsApp() {
        let size = Int64(184_000_000).asSize
        #expect(size.hasPrefix("175") && size.hasSuffix("MB"))
    }

    @Test func detail() {
        #expect(SendText.detail(running, pc: "PC") == nil)
        var p = running; p.sent = 850; p.prepared = 862; p.late = 138
        #expect(text(SendText.detail(p, pc: "PC"), "en") == "Some files are taking longer. They may be downloading from iCloud.")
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
        #expect(PhotoText.size([known, known]) == 10)
        #expect(PhotoText.size([known, unknown]) == nil)
        #expect(PhotoText.size([]) == nil)
    }

    /// People delete photos by this line: "all" only when all were looked at and all were sent.
    @Test func allSentIsOnlySaidWhenItIsTrue() {
        func scan(_ photos: Int, notSent: Int = 0, unreadable: Int = 0, limited: Bool = false, _ choice: PhotoChoice = .all) -> PhotoScan {
            var s = PhotoScan(choice); s.photos = photos; s.photosNotSent = notSent; s.unreadable = unreadable; s.isLimited = limited; return s
        }
        #expect(text(PhotoText.status(scan(1240)), "en") == "All 1,240 photos and videos were sent")
        #expect(text(PhotoText.status(scan(1240, notSent: 3)), "en") == "3 not sent yet")
        #expect(text(PhotoText.status(scan(48, limited: true)), "en") == "The 48 photos LocalFlow can see were sent")
        #expect(text(PhotoText.status(scan(1240, unreadable: 2)), "en") == "All 1,238 photos and videos were sent") // the other 2 have their own line
        #expect(text(PhotoText.status(scan(0)), "en") == "There are no photos to send")
        #expect(text(PhotoText.status(scan(0, limited: true)), "en") == "LocalFlow cannot see any photos yet")
        #expect(text(PhotoText.status(scan(312, .albums(["a"]))), "en") == "All 312 photos and videos in the chosen albums were sent") // not all of the phone
        #expect(text(PhotoText.status(scan(12, limited: true, .albums(["a"]))), "en") == "The 12 photos LocalFlow can see were sent") // the album may hold more
        #expect(text(PhotoText.status(scan(1400, notSent: 1000, .newest(1000))), "en") == "The newest 1,000 that were not sent yet")
        #expect(text(PhotoText.status(scan(1400, notSent: 7, .newest(1000))), "en") == "7 not sent yet")
        #expect(text(PhotoText.status(scan(1400, .newest(1000))), "en") == "All 1,400 photos and videos were sent") // it looked at every one
        #expect(PhotoText.isAllSent(scan(1240)))
        #expect(!PhotoText.isAllSent(scan(0)) && !PhotoText.isAllSent(scan(2, unreadable: 2)) && !PhotoText.isAllSent(scan(5, notSent: 1)))
    }

    @Test func timeLeft() {
        #expect(text(SendText.left(59), "en") == "Less than a minute left")
        #expect(text(SendText.left(61), "en")?.contains("2") == true) // rounded up
        #expect(text(SendText.left(3600), "en")?.contains("1") == true)
        #expect(text(SendText.left(600), "ar")?.hasPrefix("متبقي حوالي") == true)
        var p = running
        #expect(SendText.amount(p, speed: nil, secondsLeft: nil) == nil) // some sizes are not known
        p.bytesTotal = 1000
        #expect(SendText.amount(p, speed: nil, secondsLeft: nil)?.contains(" · ") == false)
        #expect(SendText.amount(p, speed: 10, secondsLeft: 90)?.split(separator: " · ").count == 3)
    }

    @Test func aStoppedSendWithFilesLeftCanGoOn() {
        var p = running; p.phase = .stopped(.byPerson)
        #expect(p.hasRest && !p.isActive)
        p.sent = 990; p.failed = 4; p.needsReselect = 6
        #expect(!p.hasRest)
    }

    @Test func photoTypes() {
        #expect(PhotoPickerLoader.type(of: ["com.apple.live-photo-bundle", "public.heic", "public.jpeg"]) == "public.heic")
        #expect(PhotoPickerLoader.type(of: ["com.apple.quicktime-movie"]) == "com.apple.quicktime-movie")
        #expect(PhotoPickerLoader.type(of: ["public.plain-text"]) == nil)
    }
}
