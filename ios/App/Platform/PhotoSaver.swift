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
    var add: @Sendable (URL, String) async throws -> Void = Self.addToPhotos

    func save(_ part: URL, name: String, to target: SaveTarget) async throws -> Saved {
        var detour: Saved.Detour?
        if target == .photos {
            if await mayAdd() {
                do {
                    try await add(part, name)
                    return Saved(target: .photos)
                } catch { detour = .refused }
            } else { detour = .noAccess }
        }
        return Saved(target: .files, fileName: try files.take(part, name: name), detour: detour)
    }

    @Sendable private static func addToPhotos(_ file: URL, _ name: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = (name as NSString).lastPathComponent
            PHAssetCreationRequest.forAsset().addResource(with: Kinds.isVideo(name) ? .video : .photo, fileURL: file, options: options)
        }
    }
}
