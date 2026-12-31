import LocalFlowCore
import PhotosUI
import SwiftUI

@MainActor @Observable final class LabModel {
    private(set) var busy: String?
    private(set) var message = ""
    private(set) var lines: [String: String] = UserDefaults.standard.dictionary(forKey: "lab") as? [String: String] ?? [:]

    func isDone(_ test: String) -> Bool { lines[test] != nil || !LabLog.shared.events(of: test).isEmpty }

    private func set(_ test: String, _ text: String) {
        lines[test] = text
        UserDefaults.standard.set(lines, forKey: "lab")
    }

    private func run(_ title: String, _ work: () async throws -> Void) async {
        guard busy == nil else { return }
        busy = title
        message = ""
        UIApplication.shared.isIdleTimerDisabled = true
        do { try await work() } catch {
            message = "لم يكتمل: \((error as? LabPC.Failed)?.text ?? (error as NSError).localizedDescription)"
        }
        UIApplication.shared.isIdleTimerDisabled = false
        busy = nil
        await sendReport()
    }

    // MARK: - quick tests

    func quick() async {
        await run("جارٍ القياس… اقبل الملفات على الكمبيوتر إن سأل") {
            guard let pc = LabPC.current() else { throw LabPC.Failed(text: "not paired") }
            let hello = await LabNetwork.hello(host: pc.address.host, session: .shared)
            set("PC", hello?.version ?? "?")
            LabLog.shared.add(LabEvent(test: "T1", kind: "offer"))
            LabUploads.shared.getHello(pc.address.baseURL.appending(path: "api/hello"))
            let inBackground = await finished("T1", count: 1, seconds: 20)
            set("T1", "ordinary \(hello == nil ? "FAILED" : "ok"), background \(inBackground)")
            set("T7", Keychain.token() == nil ? "FAILED" : "ok")
            set("T2", await LabNetwork.bonjour())
            let started = Date()
            let found = await LabNetwork.sweep()
            set("T2b", "\(found) in \(LabNetwork.seconds(since: started))")
            try await throughput(pc)
        }
    }

    private func throughput(_ pc: LabPC) async throws {
        let megabytes = 200.0
        let file = try LabUploads.file(megabytes: megabytes)
        let offer = try await pc.offer((0..<2).map { .init(name: LabPlan.name("T4", $0), size: Int(megabytes * 1_000_000)) })
        LabLog.shared.add(LabEvent(test: "T4", kind: "offer"))
        var started = Date()
        let (_, response) = try await LabUploads.ordinary.upload(for: pc.upload(offer: offer, name: LabPlan.name("T4", 0), row: 0), fromFile: file)
        let ordinary = megabytes / Date().timeIntervalSince(started)
        started = Date()
        LabUploads.shared.queue("T4", rows: 1..<2, offer: offer, file: file)
        let state = await finished("T4", count: 1, seconds: 180)
        let background = megabytes / Date().timeIntervalSince(started)
        UserDefaults.standard.set(ordinary, forKey: "lab-rate")
        set("T4", String(format: "ordinary %.1f MB/s (HTTP %d), background %.1f MB/s (%@)", ordinary, (response as? HTTPURLResponse)?.statusCode ?? 0, background, state))
    }

    /// Waits for uploads of the background session, whose results arrive in the log.
    private func finished(_ test: String, count: Int, seconds: Int) async -> String {
        for _ in 0..<(seconds * 5) {
            let done = LabLog.shared.events(of: test).filter { $0.kind == "done" }
            if done.count >= count { return done.map { $0.text ?? "HTTP \($0.status ?? 0)" }.joined(separator: ", ") }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return "no answer in \(seconds) s"
    }

    // MARK: - lock tests

    enum LockTest: String, CaseIterable { case T3a, T3b, T3c, T6 }

    func lock(_ test: LockTest) async {
        await run("جارٍ التحضير… اقبل الملفات على الكمبيوتر إن سأل") {
            guard let pc = LabPC.current() else { throw LabPC.Failed(text: "not paired") }
            // About a minute of work, so that it goes on well after the screen is locked.
            let rate = max(UserDefaults.standard.double(forKey: "lab-rate"), 5)
            let total = min(rate * 60, 2000)
            let count = test == .T3c ? 300 : max(4, Int(total / 20))
            let megabytes = test == .T3c ? max(0.1, total / 300) : 20
            let file = try LabUploads.file(megabytes: megabytes)
            LabPlan.remove()
            let bytes = Int(megabytes * 1_000_000)
            let offer = try await pc.offer((0..<count).map { .init(name: LabPlan.name(test.rawValue, $0), size: bytes) })
            LabLog.shared.add(LabEvent(test: test.rawValue, kind: "offer", n: count, text: "\(count) x \(bytes / 1000) KB, low power \(ProcessInfo.processInfo.isLowPowerModeEnabled), charging \(isCharging)"))
            switch test {
            case .T3a, .T3c: LabUploads.shared.queue(test.rawValue, rows: 0..<count, offer: offer, file: file)
            case .T3b: LabPlan(test: test.rawValue, offer: offer, count: count, file: file.lastPathComponent, firstPart: count / 2, isQueuedOnLeaving: true).save()
            case .T6:
                guard #available(iOS 26.0, *) else { throw LabPC.Failed(text: "needs iOS 26") }
                try LabContinued.start(count: count, offer: offer, file: file)
            }
            message = "اقفل الشاشة الآن، وانتظر دقيقتين، ثم افتح التطبيق."
        }
    }

    private var isCharging: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        return UIDevice.current.batteryState != .unplugged
    }

    // MARK: - photos

    func photos(_ results: [PHPickerResult], doneAt: Date) async {
        guard !results.isEmpty else { return }
        let results = Array(results.prefix(100)) // enough to know, and nobody waits ten minutes
        await run("جارٍ تجهيز \(results.count)…") {
            let listDelay = Date().timeIntervalSince(doneAt)
            let (first, total, all) = await LabPhotos.load(results.map { LabItem(provider: $0.itemProvider) }, limit: 120) { self.busy = "عن طريق المختار: \($0) من \(results.count)" }
            let good = all.filter { $0.problem == nil }
            let kinds = Dictionary(grouping: good, by: \.kind).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
            let problems = Dictionary(grouping: all.compactMap(\.problem), by: { $0 }).map { "\($0.key) x\($0.value.count)" }.joined(separator: ", ")
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue
            set("T5", String(format: "%d of %d items, %.0f MB; list %.2f s; first ready %.2f s; all %.1f s (%.1f per s); slowest %.1f s; over 15 s: %d; largest %.0f MB; %@; with id: %d; access %d; problems: %@",
                             all.count, results.count, Double(good.map(\.size).reduce(0, +)) / 1e6, listDelay, first, total, Double(all.count) / max(total, 0.01),
                             all.map(\.seconds).max() ?? 0, all.filter { $0.seconds > 15 }.count, Double(good.map(\.size).max() ?? 0) / 1e6,
                             kinds, results.filter { $0.assetIdentifier != nil }.count, access, problems.isEmpty ? "none" : problems))
            set("T8", await LabDirect.run(results.compactMap(\.assetIdentifier)) { self.busy = $0 })
        }
    }

    // MARK: - report

    /// Puts the report on the computer, so that nobody has to copy it.
    func sendReport() async {
        guard let pc = LabPC.current() else { return }
        let file = FileManager.default.temporaryDirectory.appending(path: "lab-report.txt")
        let data = Data(report().utf8), name = "LocalFlow lab/report.txt"
        guard (try? data.write(to: file)) != nil, let offer = try? await pc.offer([.init(name: name, size: data.count)]) else { return }
        _ = try? await LabUploads.ordinary.upload(for: pc.upload(offer: offer, name: name, row: 0), fromFile: file)
    }

    func report() -> String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var out = ["LocalFlow lab, build \(build)", "\(model), iOS \(UIDevice.current.systemVersion), PC \(lines["PC"] ?? "?")"]
        for test in ["T1", "T2", "T2b", "T4", "T5", "T8", "T7"] { out.append("\(test): \(lines[test] ?? "not run")") }
        for test in LockTest.allCases { out.append("\(test.rawValue): \(Self.summary(LabLog.shared.events(of: test.rawValue)))") }
        return out.joined(separator: "\n")
    }

    /// Times count from the moment the app went to the background.
    static func summary(_ events: [LabEvent]) -> String {
        guard let offer = events.first else { return "not run" }
        let done = events.filter { $0.kind == "done" }
        let left = events.first { $0.kind == "background" }?.at
        func after(_ date: Date?) -> String { left.flatMap { l in date.map { String(format: "%.0f s", $0.timeIntervalSince(l)) } } ?? "-" }
        let good = done.filter { $0.status == 200 }
        let answers = Dictionary(grouping: done.filter { $0.status != 200 }, by: { $0.text ?? "HTTP \($0.status ?? 0)" }).map { "\($0.key) x\($0.value.count)" }.sorted()
        let back = events.first { event in event.kind == "active" && left.map { event.at > $0 } == true }?.at
        let whileAway = good.filter { event in left.map { event.at > $0 } == true && back.map { event.at < $0 } != false }
        let times = good.map(\.at).sorted()
        let gap = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }.max() ?? 0
        let queued = events.filter { $0.kind == "queued" }
        return [
            offer.text ?? "", "ok \(good.count) of \(offer.n ?? 0)", "while away \(whileAway.count)", "last ok at \(after(times.last))", "longest gap \(Int(gap)) s",
            "locked at \(after(events.first { $0.kind == "locked" }?.at))", "back at \(after(back))",
            "queued \(queued.map { "\($0.n ?? 0) at \(after($0.at))" }.joined(separator: " + "))",
            "woken \(events.filter { $0.kind == "woken" }.count)x", "expired at \(after(events.first { $0.kind == "expired" }?.at))",
            answers.isEmpty ? "no errors" : answers.joined(separator: ", "),
        ].joined(separator: "; ")
    }
}
