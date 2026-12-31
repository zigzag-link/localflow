import BackgroundTasks
import Foundation
import UIKit

/// What a lock test still has to do. On disk, because iOS may relaunch the app for it.
struct LabPlan: Codable {
    var test: String
    var offer: String
    var count: Int
    var file: String
    /// Files queued at first; the rest follow from the wake-up when these are done.
    var firstPart: Int
    var isQueuedOnLeaving: Bool

    static let url = SharedPaths.container.appending(path: "lab-plan.json")
    static func load() -> LabPlan? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LabPlan.self, from: $0) } }
    func save() { try? JSONEncoder().encode(self).write(to: Self.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    static func remove() { try? FileManager.default.removeItem(at: url) }

    static func name(_ test: String, _ n: Int) -> String { "LocalFlow lab/lab-\(test)-\(n).bin" }
}

final class LabUploads: NSObject, URLSessionDownloadDelegate, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = LabUploads()
    static let identifier = "com.zigzag.localflow.lab"
    static let folder = SharedPaths.container.appending(path: "lab")

    private let lock = NSLock()
    private var wakeDone: (@Sendable () -> Void)?

    private(set) lazy var background: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    static let ordinary: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    /// A file of random bytes, made once.
    static func file(megabytes: Double) throws -> URL {
        let bytes = Int(megabytes * 1_000_000)
        let url = folder.appending(path: "\(bytes).bin")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var chunk = Data(count: 1_000_000)
        chunk.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        let part = url.appendingPathExtension("part")
        FileManager.default.createFile(atPath: part.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let handle = try FileHandle(forWritingTo: part)
        var left = bytes
        while left > 0 {
            try handle.write(contentsOf: chunk.prefix(left))
            left -= min(left, chunk.count)
        }
        try handle.close()
        try FileManager.default.moveItem(at: part, to: url)
        return url
    }

    func queue(_ test: String, rows: Range<Int>, offer: String, file: URL) {
        guard let pc = LabPC.current() else { return }
        for n in rows {
            let task = background.uploadTask(with: pc.upload(offer: offer, name: LabPlan.name(test, n), row: n), fromFile: file)
            task.taskDescription = "\(test) \(n)"
            task.resume()
        }
        LabLog.shared.add(LabEvent(test: test, kind: "queued", n: rows.count))
    }

    func getHello(_ url: URL) {
        let task = background.downloadTask(with: url)
        task.taskDescription = "T1 0"
        task.resume()
    }

    // MARK: - the app comes and goes

    @MainActor func watchTheApp() {
        _ = background // reconnects to uploads that went on without us
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LabUploads.shared.left() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            LabLog.shared.add(LabEvent(test: "app", kind: "active"))
        }
        center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in
            LabLog.shared.add(LabEvent(test: "app", kind: "locked"))
        }
    }

    @MainActor private func left() {
        LabLog.shared.add(LabEvent(test: "app", kind: "background"))
        guard var plan = LabPlan.load(), plan.isQueuedOnLeaving else { return }
        plan.isQueuedOnLeaving = false
        plan.save()
        let grace = UIApplication.shared.beginBackgroundTask()
        queue(plan.test, rows: 0..<plan.firstPart, offer: plan.offer, file: Self.folder.appending(path: plan.file))
        UIApplication.shared.endBackgroundTask(grace)
    }

    func woken(_ done: @escaping @Sendable () -> Void) {
        LabLog.shared.add(LabEvent(test: "app", kind: "woken"))
        lock.withLock { wakeDone = done }
        _ = background
    }

    // MARK: - delegate

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let label = (task.taskDescription ?? "").split(separator: " ")
        guard label.count == 2, let n = Int(label[1]) else { return }
        let test = String(label[0])
        LabLog.shared.add(LabEvent(test: test, kind: "done", n: n, status: (task.response as? HTTPURLResponse)?.statusCode,
                                   text: (error as NSError?).map { "\($0.domain) \($0.code)" }))
        guard let plan = LabPlan.load(), plan.test == test, !plan.isQueuedOnLeaving, plan.firstPart < plan.count else { return }
        lock.withLock {
            let events = LabLog.shared.events(of: test)
            guard events.filter({ $0.kind == "queued" }).count == 1, events.filter({ $0.kind == "done" }).count >= plan.firstPart else { return }
            queue(test, rows: plan.firstPart..<plan.count, offer: plan.offer, file: Self.folder.appending(path: plan.file))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = lock.withLock { let d = wakeDone; wakeDone = nil; return d }
        guard let done else { return }
        DispatchQueue.main.async { done() }
    }
}

final class LabAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        LabUploads.shared.watchTheApp()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping @Sendable () -> Void) {
        LabUploads.shared.woken(completionHandler)
    }
}

/// iOS 26 and later: work the person started, which the system shows and lets go on.
@available(iOS 26.0, *)
enum LabContinued {
    static let identifier = "com.zigzag.localflow.lab.send"
    @MainActor private static var isRegistered = false
    @MainActor private static var work: (@MainActor (BGContinuedProcessingTask) -> Void)?

    @MainActor static func start(count: Int, offer: String, file: URL) throws {
        work = { task in run(task, count: count, offer: offer, file: file) }
        if !isRegistered {
            isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                nonisolated(unsafe) let task = task // delivered on the main queue
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask else { return }
                    work?(task)
                }
            }
            guard isRegistered else { throw LabPC.Failed(text: "not registered") }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "LocalFlow", subtitle: "\(count)")
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
    }

    @MainActor private static func run(_ task: BGContinuedProcessingTask, count: Int, offer: String, file: URL) {
        LabLog.shared.add(LabEvent(test: "T6", kind: "queued", n: count))
        task.progress.totalUnitCount = Int64(count)
        let uploads = Task { @MainActor in
            guard let pc = LabPC.current() else { return }
            await withTaskGroup(of: Void.self) { group in
                var next = 0
                func add() {
                    guard next < count, !Task.isCancelled else { return }
                    let n = next
                    next += 1
                    group.addTask {
                        var event = LabEvent(test: "T6", kind: "done", n: n)
                        do {
                            let (_, response) = try await LabUploads.ordinary.upload(for: pc.upload(offer: offer, name: LabPlan.name("T6", n), row: n), fromFile: file)
                            event.status = (response as? HTTPURLResponse)?.statusCode
                        } catch { event.text = "\((error as NSError).domain) \((error as NSError).code)" }
                        event.at = Date()
                        LabLog.shared.add(event)
                    }
                }
                for _ in 0..<4 { add() }
                for await _ in group {
                    task.progress.completedUnitCount += 1
                    add()
                }
            }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in // may come on any queue
            LabLog.shared.add(LabEvent(test: "T6", kind: "expired"))
            uploads.cancel()
        }
    }
}
