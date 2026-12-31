import Foundation
import LocalFlowCore

/// What the app may say about the photos on this phone. People delete by it, so it never claims more than was looked at.
enum PhotoText {
    static func status(_ scan: PhotoScan) -> LocalizedStringResource {
        let seen = scan.photos - scan.unreadable
        return if case .newest = scan.choice, scan.isEnough { "The newest \(scan.photosNotSent) that were not sent yet" } // there may be more
            else if scan.photosNotSent > 0 { "\(scan.photosNotSent) not sent yet" }
            else if seen == 0 { scan.isLimited ? "LocalFlow cannot see any photos yet" : "There are no photos to send" }
            else if case .albums = scan.choice { "All \(seen) photos and videos in the chosen albums were sent" }
            else if scan.isLimited { "The \(seen) photos LocalFlow can see were sent" }
            else { "All \(seen) photos and videos were sent" }
    }

    static func isAllSent(_ scan: PhotoScan) -> Bool { scan.photosNotSent == 0 && scan.photos > scan.unreadable }

    /// "1,702 files · 6.8 GB": a photo can be several files, and the progress counts files.
    static func amount(_ items: [SendItem]) -> String {
        let files = String(localized: "\(items.count) files")
        guard let size = size(items) else { return files }
        return "\(files) · \(size.asSize)"
    }

    /// Only when every size is known: half a sum would mislead.
    static func size(_ items: [SendItem]) -> Int64? {
        var sum: Int64 = 0
        for item in items { guard let size = item.size else { return nil }; sum += size }
        return items.isEmpty ? nil : sum
    }
}
