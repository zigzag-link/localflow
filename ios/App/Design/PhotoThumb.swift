import Photos
import SwiftUI

/// A small picture of a photo in the library, or an icon when there is none to show.
struct PhotoThumb: View {
    let assetID: String?
    @State private var image: UIImage?

    var body: some View {
        Rectangle().fill(.brand(.soft))
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(.tint) }
            }
            .clipShape(.rect(cornerRadius: 12))
            .accessibilityHidden(true)
            .task(id: assetID) { image = await Self.load(assetID) }
    }

    @concurrent private static func load(_ id: String?) async -> UIImage? {
        guard let id, PhotoLibrary.hasAccess(), let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat // calls back once
        options.resizeMode = .fast
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 180, height: 180), contentMode: .aspectFill, options: options) { @Sendable image, _ in done.resume(returning: image) }
        }
    }
}
