import Foundation
import Photos

/// The same photos read straight from the library, which needs a permission. First without the network,
/// which tells how many originals are on the phone at all.
enum LabDirect {
    struct Outcome: Sendable { var bytes: Int64 = 0; var seconds = 0.0; var problem: String? }

    static func run(_ ids: [String], progress: @escaping @MainActor (String) -> Void) async -> String {
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else { return "no permission (\(access.rawValue))" }
        var started = Date()
        let local = await all(ids, network: false, limit: 120) { n in await progress("من الموبايل مباشرة: \(n) من \(ids.count)") }
        let localTime = Date().timeIntervalSince(started)
        let good = local.filter { $0.value.problem == nil }
        let missing = ids.filter { local[$0]?.problem != nil }
        let megabytes = Double(good.values.map(\.bytes).reduce(0, +)) / 1e6
        var text = String(format: "access %d; tried %d; on the phone %d, %.0f MB in %.1f s (%.1f per s, %.0f MB/s); not on the phone %d (%@)",
                          access.rawValue, local.count, good.count, megabytes, localTime, Double(good.count) / max(localTime, 0.01), megabytes / max(localTime, 0.01),
                          missing.count, reasons(local))
        if !missing.isEmpty {
            started = Date()
            let few = Array(missing.prefix(10))
            let cloud = await all(few, network: true, limit: 90) { n in await progress("من iCloud: \(n) من \(few.count)") }
            let ok = cloud.values.filter { $0.problem == nil }
            text += String(format: "; from iCloud %d of %d, %.0f MB in %.1f s (%@)", ok.count, few.count, Double(ok.map(\.bytes).reduce(0, +)) / 1e6, Date().timeIntervalSince(started), reasons(cloud))
        }
        return text
    }

    private static func reasons(_ all: [String: Outcome]) -> String {
        let list = Dictionary(grouping: all.values.compactMap(\.problem), by: { $0 }).map { "\($0.key) x\($0.value.count)" }.sorted()
        return list.isEmpty ? "no errors" : list.joined(separator: ", ")
    }

    private static func all(_ ids: [String], network: Bool, limit: Double, progress: @escaping @Sendable (Int) async -> Void) async -> [String: Outcome] {
        let end = Date() + limit
        return await withTaskGroup(of: (String, Outcome).self) { group in
            var left = ids[...]
            var done: [String: Outcome] = [:]
            func add() {
                guard Date() < end, let id = left.popFirst() else { return }
                group.addTask { (id, await one(id, network: network)) }
            }
            for _ in 0..<4 { add() }
            for await (id, outcome) in group {
                done[id] = outcome
                if done.count % 5 == 0 { await progress(done.count) }
                add()
            }
            return done
        }
    }

    private static func one(_ id: String, network: Bool) async -> Outcome {
        let started = Date()
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return Outcome(problem: "not visible") }
        let resources = PHAssetResource.assetResources(for: asset)
        // the edited version when there is one
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = wanted.lazy.compactMap({ type in resources.first { $0.type == type } }).first else { return Outcome(problem: "no resource") }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = network
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return Outcome(bytes: Int64(size), seconds: Date().timeIntervalSince(started))
        } catch { return Outcome(problem: "\((error as NSError).domain) \((error as NSError).code)") }
    }
}
