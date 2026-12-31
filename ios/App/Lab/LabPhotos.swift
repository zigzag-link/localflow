import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LabPhotoPicker: UIViewControllerRepresentable {
    var picked: ([PHPickerResult]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(picked: picked) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = 0
        configuration.preferredAssetRepresentationMode = .current
        configuration.filter = .any(of: [.images, .videos])
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let picked: ([PHPickerResult]) -> Void
        init(picked: @escaping ([PHPickerResult]) -> Void) { self.picked = picked }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { picked(results) }
    }
}

/// An item provider only ever used by the one task that loads it.
struct LabItem: @unchecked Sendable { let provider: NSItemProvider }

private final class Loading: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Progress?
    private var isCanceled = false
    var progress: Progress? {
        get { lock.withLock { stored } }
        set { if lock.withLock({ stored = newValue; return isCanceled }) { newValue?.cancel() } }
    }
    func cancel() { lock.withLock { isCanceled = true; return stored }?.cancel() }
}

struct LabPhotoResult: Sendable {
    var size: Int64 = 0
    var kind = "?"
    var seconds = 0.0
    var problem: String?
}

enum LabPhotos {
    /// Loads every picked item, 4 at a time, the way the app will. Copies are measured and deleted.
    /// Stops after `limit` seconds.
    static func load(_ items: [LabItem], limit: Double, progress: @escaping @MainActor (Int) -> Void) async -> (first: Double, total: Double, all: [LabPhotoResult]) {
        let started = Date()
        let end = started + limit
        return await withTaskGroup(of: LabPhotoResult.self) { group in
            var left = items[...]
            var all: [LabPhotoResult] = []
            var first = 0.0
            func add() {
                guard Date() < end, let item = left.popFirst() else { return }
                group.addTask { await load(item) }
            }
            for _ in 0..<4 { add() }
            group.addTask { try? await Task.sleep(for: .seconds(limit)); return LabPhotoResult(kind: "limit") }
            for await result in group {
                if result.kind == "limit" { group.cancelAll(); break }
                if all.isEmpty { first = Date().timeIntervalSince(started) }
                all.append(result)
                add()
                if all.count % 5 == 0 || all.count == items.count { await progress(all.count) }
                if all.count == items.count { group.cancelAll(); break }
            }
            return (first, Date().timeIntervalSince(started), all)
        }
    }

    private static func load(_ item: LabItem) async -> LabPhotoResult {
        let started = Date()
        let type = item.provider.registeredTypeIdentifiers.first {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
        }
        guard let type else { return LabPhotoResult(problem: "no image or movie type") }
        let loading = Loading()
        var result = await withTaskCancellationHandler { await withCheckedContinuation { (done: CheckedContinuation<LabPhotoResult, Never>) in
            loading.progress = item.provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable url, error in
                guard let url else {
                    let e = error as NSError?
                    return done.resume(returning: LabPhotoResult(problem: "\(e?.domain ?? "?") \(e?.code ?? 0)"))
                }
                let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                do {
                    try FileManager.default.moveItem(at: url, to: copy)
                    let size = try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    try? FileManager.default.removeItem(at: copy)
                    done.resume(returning: LabPhotoResult(size: Int64(size), kind: url.pathExtension.lowercased()))
                } catch { done.resume(returning: LabPhotoResult(problem: "move \((error as NSError).code)")) }
            }
        } } onCancel: { loading.cancel() }
        result.seconds = Date().timeIntervalSince(started)
        return result
    }
}
