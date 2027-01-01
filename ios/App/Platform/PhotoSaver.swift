import Foundation
import LocalFlowCore
import Photos

/// Photos and videos go to Photos, and everything else, or what Photos does not take, to the folder in the Files app.
struct PhotoSaver: FileSaver {
    var files = ReceivedFiles(folder: .documentsDirectory)
    var mayAdd: @Sendable () async -> Bool = {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }
    var add: @Sendable (URL, String, @escaping @Sendable (Saved) -> Void) async throws -> Void = Self.addToPhotos

    func save(_ part: URL, name: String, to target: SaveTarget, about: @escaping @Sendable (Saved) -> Void) async throws -> Saved {
        var detour: Saved.Detour?
        if target == .photos {
            if await mayAdd() {
                do {
                    try await add(part, name, about)
                    return Saved(target: .photos)
                } catch { detour = .refused }
            } else { detour = .noAccess }
        }
        return Saved(target: .files, fileName: try files.take(part, name: name) { [detour] in about(Saved(target: .files, fileName: $0, detour: detour)) }, detour: detour)
    }

    /// Photos can only be looked through with access to the library.
    func isThere(_ saved: Saved) async -> Bool {
        if let place = saved.fileName { return files.isThere(place) }
        guard let id = saved.assetID, PhotoLibrary.hasAccess() else { return false }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).count > 0
    }

    @Sendable private static func addToPhotos(_ file: URL, _ name: String, _ about: @escaping @Sendable (Saved) -> Void) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = (name as NSString).lastPathComponent
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: Kinds.isVideo(name) ? .video : .photo, fileURL: file, options: options)
            about(Saved(target: .photos, assetID: request.placeholderForCreatedAsset?.localIdentifier))
        }
    }
}
