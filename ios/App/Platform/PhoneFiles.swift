import Foundation
import LocalFlowCore

/// Prepares what is chosen on this phone, also after the app was closed.
struct PhoneFiles: ItemSource {
    let picked: PickedFiles
    let photos = PhotoLibrary()

    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        try await item.pick == nil ? photos.prepare(item, into: folder, mayDownload: mayDownload) : picked.prepare(item, into: folder, mayDownload: mayDownload)
    }
}
