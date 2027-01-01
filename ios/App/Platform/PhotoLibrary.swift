import Foundation
import LocalFlowCore
import Photos

/// Reads the photo library itself: nothing is picked one by one, and every file of a photo is there.
struct PhotoLibrary: ItemSource {
    /// The files of a photo that a person could miss after deleting it from the phone. The rest is Apple's
    /// own bookkeeping about an edit.
    static let wanted: [PHAssetResourceType] = [.photo, .alternatePhoto, .video, .audio, .pairedVideo, .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]
    private static let edited: Set<PHAssetResourceType> = [.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]

    static func hasAccess() -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func isLimited() -> Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited }

    static func wasRefused() -> Bool { [.denied, .restricted].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    static func askForAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// Every frame of a burst counts: Photos shows one of them and hides the others from a plain fetch.
    /// Hidden photos stay out unless they are asked for by name, and the app says so.
    private static func options(named: Bool) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = named
        return options
    }

    private static func newestFirst(named: Bool) -> PHFetchOptions {
        let options = options(named: named)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    /// Lists the files of the chosen photos, newest photo first, and what of them was not sent yet.
    /// nil when a chosen album is gone: "all in the chosen albums" would be said without it.
    @concurrent static func scan(_ choice: PhotoChoice, record: SentRecord, kept: PhotoFiles, progress: @escaping @Sendable (Int) -> Void) async -> PhotoScan? {
        var scan = PhotoScan(choice)
        scan.isLimited = isLimited()
        let options = newestFirst(named: false)
        var places = [PHFetchResult<PHAsset>](), isAlbums = false
        if case .albums(let ids) = choice {
            let albums = collections(ids)
            guard albums.count == ids.count else { return nil }
            places = albums.map { PHAsset.fetchAssets(in: $0, options: options) }
            isAlbums = true
        } else { places = [PHAsset.fetchAssets(with: options)] }
        let batch = UUID()
        var seen: Set<String> = [] // a photo can be in two albums
        for assets in places {
            for i in 0..<assets.count {
                if Task.isCancelled || scan.isEnough { return scan }
                autoreleasepool {
                    let found = assets.object(at: i)
                    for asset in isAlbums ? wholeBurst(found, options) : [found] {
                        let id = asset.localIdentifier
                        guard !isAlbums || seen.insert(id).inserted else { continue }
                        let files = kept.files(of: id, changed: asset.modificationDate) { items(of: asset, batch: batch) }
                        scan.add(files.map {
                            var item = SendItem(batch: batch, assetID: id, part: $0.part, key: $0.key, name: $0.name, size: $0.size)
                            item.folder = month(of: asset)
                            return item
                        }, of: id, record: record)
                    }
                }
                if scan.photos % 200 == 0 { progress(scan.photos) }
            }
        }
        return scan
    }

    /// Every file of the photos that were ticked in the picker.
    @concurrent static func files(ofPhotos ids: [String]) async -> [SendItem] {
        let options = newestFirst(named: true), batch = UUID()
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options)
        var seen: Set<String> = [] // two frames of one burst can both be ticked
        return (0..<assets.count).flatMap { i in
            autoreleasepool { wholeBurst(assets.object(at: i), options).filter { seen.insert($0.localIdentifier).inserted }.flatMap { items(of: $0, batch: batch) } }
        }
    }

    /// Only one frame of a burst may be in an album or ticked, but deleting it in Photos deletes them all.
    private static func wholeBurst(_ asset: PHAsset, _ options: PHFetchOptions) -> [PHAsset] {
        guard let burst = asset.burstIdentifier else { return [asset] }
        let frames = PHAsset.fetchAssets(withBurstIdentifier: burst, options: options)
        return frames.count == 0 ? [asset] : (0..<frames.count).map { frames.object(at: $0) }
    }

    struct Album: Identifiable, Sendable {
        let id: String, name: String, count: Int
        /// Its newest photo, to show.
        let cover: String?
    }

    /// The person's own albums, after the few of Apple's that are worth sending by themselves. Shared albums hold
    /// smaller copies of other people's photos, so they are left out.
    @concurrent static func albums() async -> [Album] {
        let own = PHFetchOptions()
        own.sortDescriptors = [NSSortDescriptor(key: "localizedTitle", ascending: true)]
        let apples: [PHAssetCollectionSubtype] = [.smartAlbumFavorites, .smartAlbumVideos, .smartAlbumScreenshots]
        let places = apples.map { PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: $0, options: nil) } + [PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: own)]
        let options = newestFirst(named: false)
        return places.flatMap { place in
            (0..<place.count).compactMap { i in
                let album = place.object(at: i)
                guard album.assetCollectionSubtype != .albumCloudShared else { return nil }
                let assets = PHAsset.fetchAssets(in: album, options: options)
                return assets.count == 0 ? nil : Album(id: album.localIdentifier, name: album.localizedTitle ?? "–", count: assets.count, cover: assets.firstObject?.localIdentifier)
            }
        }
    }

    private static func collections(_ ids: [String]) -> [PHAssetCollection] {
        let found = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: ids, options: nil)
        return (0..<found.count).map { found.object(at: $0) }
    }

    private static func items(of asset: PHAsset, batch: UUID) -> [SendItem] {
        let resources = PHAssetResource.assetResources(for: asset)
        let original = resources.first { $0.type == .photo || $0.type == .video }?.originalFilename ?? "IMG"
        let changed = Int(asset.modificationDate?.timeIntervalSince1970 ?? 0)
        return numbered(resources).map { part, resource in
            let isEdit = edited.contains(resource.type)
            var name = resource.originalFilename
            if isEdit { // the library calls every edit "FullSizeRender"
                let ext = (name as NSString).pathExtension
                name = (original as NSString).deletingPathExtension + "-edited" + (ext.isEmpty ? "" : ".\(ext)")
            }
            var item = SendItem(batch: batch, assetID: asset.localIdentifier, part: part,
                                key: "\(asset.localIdentifier)#\(part)" + (isEdit ? "#\(changed)" : ""), name: name, size: size(of: resource))
            item.folder = month(of: asset)
            return item
        }
    }

    /// The same for every file of a photo.
    private static func month(of asset: PHAsset) -> String? { asset.creationDate.map { Names.month(of: $0) } }

    /// For photos the picker hands over itself.
    @concurrent static func months(ofPhotos ids: [String]) async -> [String: String] {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options(named: true))
        var months: [String: String] = [:]
        assets.enumerateObjects { asset, _, _ in months[asset.localIdentifier] = month(of: asset) }
        return months
    }

    /// The wanted files, each with a number that finds it again: its type, and which one of that type.
    private static func numbered(_ resources: [PHAssetResource]) -> [(Int, PHAssetResource)] {
        var seen: [Int: Int] = [:]
        return resources.filter { wanted.contains($0.type) }.map { resource in
            let type = resource.type.rawValue
            defer { seen[type, default: 0] += 1 }
            return (type + 1000 * seen[type, default: 0], resource)
        }
    }

    /// Known before anything is loaded from iOS 27 on; without it a file is measured once it is prepared.
    private static func size(of resource: PHAssetResource) -> Int64? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) { return resource.dataSize.map { Int64($0) } }
        #endif
        return nil
    }

    enum Failure: Error { case gone }

    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile {
        guard let id = item.assetID, let part = item.part, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: Self.options(named: true)).firstObject,
              let resource = Self.numbered(PHAssetResource.assetResources(for: asset)).first(where: { $0.0 == part })?.1 else { throw Failure.gone }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = mayDownload
        let file = folder.appending(path: item.id.uuidString).appendingPathExtension((resource.originalFilename as NSString).pathExtension)
        try? FileManager.default.removeItem(at: file)
        do { try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options) } catch {
            try? FileManager.default.removeItem(at: file)
            if !mayDownload, (error as? PHPhotosError)?.code == .networkAccessRequired { throw OnlyInCloud() }
            throw error
        }
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
        return PreparedFile(file: file, suggestedName: resource.originalFilename)
    }
}
