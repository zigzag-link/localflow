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
private struct Item: @unchecked Sendable { let provider: NSItemProvider }

struct LabPhotoResult: Sendable {
    var size: Int64 = 0
    var kind = "?"
    var seconds = 0.0
    var problem: String?
}

enum LabPhotos {
    /// Loads every picked item, 4 at a time, the way the app will. Copies are measured and deleted.
    static func load(_ results: [PHPickerResult], progress: @escaping @MainActor (Int) -> Void) async -> (first: Double, total: Double, all: [LabPhotoResult]) {
        let items = results.map { Item(provider: $0.itemProvider) }
        let started = Date()
        return await withTaskGroup(of: LabPhotoResult.self) { group in
            var left = items[...]
            var all: [LabPhotoResult] = []
            var first = 0.0
            func add() {
                guard let item = left.popFirst() else { return }
                group.addTask { await load(item) }
            }
            for _ in 0..<4 { add() }
            for await result in group {
                if all.isEmpty { first = Date().timeIntervalSince(started) }
                all.append(result)
                add()
                if all.count % 10 == 0 || all.count == items.count { await progress(all.count) }
            }
            return (first, Date().timeIntervalSince(started), all)
        }
    }

    private static func load(_ item: Item) async -> LabPhotoResult {
        let started = Date()
        let type = item.provider.registeredTypeIdentifiers.first {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
        }
        guard let type else { return LabPhotoResult(problem: "no image or movie type") }
        var result = await withCheckedContinuation { (done: CheckedContinuation<LabPhotoResult, Never>) in
            _ = item.provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable url, error in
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
        }
        result.seconds = Date().timeIntervalSince(started)
        return result
    }
}
