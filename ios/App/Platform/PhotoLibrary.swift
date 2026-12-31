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

    static func wasRefused() -> Bool { [.denied, .restricted].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    static func askForAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    struct Scan: Sendable {
        var all: [SendItem] = []
        var notSent: [SendItem] = []
        var photos = 0, photosNotSent = 0
        /// Photos without any file that could be sent. They are never counted as sent.
        var unreadable = 0
        /// The person allowed only some photos: the rest cannot even be counted.
        var isLimited = false
        /// The first photos that were not sent yet, to show.
        var newest: [String] = []
    }

    /// Every frame of a burst counts: Photos shows one of them and hides the others from a plain fetch.
    /// Hidden photos stay out unless they are asked for by name, and the app says so.
    private static func options(named: Bool) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = named
        return options
    }

    /// Lists every file, newest photo first. `ids` limits it to the chosen photos.
    @concurrent static func scan(ids: [String]? = nil, record: SentRecord, progress: @escaping @Sendable (Int) -> Void) async -> Scan {
        let options = options(named: ids != nil)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = ids.map { PHAsset.fetchAssets(withLocalIdentifiers: $0, options: options) } ?? PHAsset.fetchAssets(with: options)
        let batch = UUID()
        var scan = Scan()
        scan.photos = assets.count
        scan.isLimited = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
        for i in 0..<assets.count {
            if Task.isCancelled { break }
            autoreleasepool {
                let asset = assets.object(at: i)
                let files = items(of: asset, batch: batch)
                if files.isEmpty { scan.unreadable += 1 }
                scan.all += files
                let new = files.filter { !record.contains($0.key!) }
                scan.notSent += new
                if !new.isEmpty {
                    scan.photosNotSent += 1
                    if scan.newest.count < 5 { scan.newest.append(asset.localIdentifier) }
                }
            }
            if i % 200 == 0 { progress(i) }
        }
        return scan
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
            return SendItem(batch: batch, assetID: asset.localIdentifier, part: part,
                            key: "\(asset.localIdentifier)#\(part)" + (isEdit ? "#\(changed)" : ""), name: name, size: size(of: resource))
        }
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
