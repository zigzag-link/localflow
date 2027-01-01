import Foundation

/// The folder that the Files app shows. Nothing in it is ever replaced.
public struct ReceivedFiles: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    /// Two files of the same name may be saved at the same moment.
    private static let oneAtATime = NSLock()

    /// Moves the file here and returns its place. A folder sent from the computer stays a folder. `about` hears the
    /// place before the file is moved there.
    public func take(_ file: URL, name: String, about: (String) -> Void = { _ in }) throws -> String {
        var path = name.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }.map { Self.short($0) }
        let last = path.popLast() ?? "file"
        return try Self.oneAtATime.withLock {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var place = ""
            for part in path { place = try makeFolder(part, in: place) }
            place = freePlace(last, in: place) { !isThere($0) }
            about(place)
            try FileManager.default.moveItem(at: file, to: folder.appending(path: place))
            return place
        }
    }

    public func isThere(_ place: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: place).path) }

    /// A file can have the name of the folder already.
    private func makeFolder(_ name: String, in parent: String) throws -> String {
        var isFolder: ObjCBool = false
        let place = freePlace(name, in: parent) { !FileManager.default.fileExists(atPath: folder.appending(path: $0).path, isDirectory: &isFolder) || isFolder.boolValue }
        try FileManager.default.createDirectory(at: folder.appending(path: place), withIntermediateDirectories: true)
        return place
    }

    /// The name itself, or the first number behind it that will do.
    private func freePlace(_ name: String, in parent: String, _ willDo: (String) -> Bool) -> String {
        var n = 0
        while true {
            let (base, ext) = Self.parts(n == 0 ? name : Self.short(name, to: 240))
            let place = (parent.isEmpty ? "" : parent + "/") + (n == 0 ? name : "\(base) (\(n))\(ext)")
            if willDo(place) { return place }
            n += 1
        }
    }

    private static func parts(_ name: String) -> (base: String, ext: String) {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty || ext.utf8.count > 20 ? (name, "") : (String(name.dropLast(ext.count + 1)), ".\(ext)")
    }

    /// A name may have 255 bytes here, which two hundred Arabic letters are more than. Leaves room for a number.
    private static func short(_ name: String, to most: Int = 255) -> String {
        guard name.utf8.count > most else { return name }
        var (base, ext) = parts(name)
        while base.utf8.count + ext.utf8.count > 240 { base.removeLast() }
        return base + ext
    }
}
