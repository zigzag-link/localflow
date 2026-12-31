import LocalFlowCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The photo picker. It needs no permission, and hands the whole choice over at once.
struct PhotoPicker: UIViewControllerRepresentable {
    /// Photos to have ticked already: the ones a closed app could not send.
    var preselected: [String] = []
    var isMostCompatible: Bool
    var picked: ([PHPickerResult]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(picked: picked) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared()) // gives identifiers, still without a permission
        configuration.selectionLimit = 0
        configuration.filter = .any(of: [.images, .videos])
        configuration.preferredAssetRepresentationMode = isMostCompatible ? .compatible : .current
        configuration.preselectedAssetIdentifiers = preselected
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let picked: ([PHPickerResult]) -> Void
        init(picked: @escaping ([PHPickerResult]) -> Void) { self.picked = picked }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { picked(results) }
    }
}

/// Loads one picked photo at a time, when the send engine asks for it.
final class PhotoPickerLoader: ItemSource, @unchecked Sendable { // the providers are only read, each by one task
    private let providers: [UUID: NSItemProvider]

    init(_ providers: [UUID: NSItemProvider]) { self.providers = providers }

    enum Failure: Error { case notAPhotoOrVideo, noFile }

    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        let id = item.id
        guard let provider = providers[id], let type = Self.type(of: provider.registeredTypeIdentifiers) else { throw Failure.notAPhotoOrVideo }
        let name = provider.suggestedName
        return try await withCheckedThrowingContinuation { done in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable url, error in
                done.resume(with: Result {
                    guard let url else { throw error ?? Failure.noFile }
                    // iOS deletes its copy as soon as this returns.
                    let own = folder.appending(path: id.uuidString).appendingPathExtension(url.pathExtension)
                    try? FileManager.default.removeItem(at: own)
                    try FileManager.default.moveItem(at: url, to: own)
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: own.path)
                    return PreparedFile(file: own, suggestedName: name)
                })
            }
        }
    }

    /// A Live Photo offers a bundle first; its still image comes after.
    static func type(of identifiers: [String]) -> String? {
        identifiers.first {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
        }
    }
}
