import Foundation

/// The folder that the Files app shows. Nothing in it is ever replaced.
public struct ReceivedFiles: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    /// Two files of the same name may be saved at the same moment.
    private static let oneAtATime = NSLock()

    /// Moves the file here and returns its place. A folder sent from the computer stays a folder.
    public func take(_ file: URL, name: String) throws -> String {
        var path = name.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }.map { Self.short($0) }
        let last = path.popLast() ?? "file"
        if !path.isEmpty { try FileManager.default.createDirectory(at: folder.appending(path: path.joined(separator: "/")), withIntermediateDirectories: true) } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let (base, ext) = Self.parts(last)
        var n = 0
        while true {
            let place = (path + [n == 0 ? last : "\(base) (\(n))\(ext)"]).joined(separator: "/")
            do {
                try Self.oneAtATime.withLock { try FileManager.default.moveItem(at: file, to: folder.appending(path: place)) }
                return place
            } catch CocoaError.fileWriteFileExists { n += 1 }
        }
    }

    private static func parts(_ name: String) -> (base: String, ext: String) {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty || ext.utf8.count > 20 ? (name, "") : (String(name.dropLast(ext.count + 1)), ".\(ext)")
    }

    /// A name may have 255 bytes here, which two hundred Arabic letters are more than. Leaves room for a number.
    private static func short(_ name: String) -> String {
        guard name.utf8.count > 255 else { return name }
        var (base, ext) = parts(name)
        while base.utf8.count + ext.utf8.count > 240 { base.removeLast() }
        return base + ext
    }
}
