import Foundation
import UniformTypeIdentifiers

public enum Names {
    /// The name a file gets on the PC. The picker suggests one, often without an extension.
    public static func fileName(suggested: String?, loaded: URL, index: Int) -> String {
        let ext = loaded.pathExtension
        guard let suggested, !suggested.isEmpty else {
            return String(format: "IMG_%04d", index + 1) + (ext.isEmpty ? "" : ".\(ext)")
        }
        let own = (suggested as NSString).pathExtension
        if ext.isEmpty || own.lowercased() == ext.lowercased() { return suggested }
        if !own.isEmpty, let a = UTType(filenameExtension: own), a == UTType(filenameExtension: ext) { return suggested }
        return "\(suggested).\(ext)"
    }

    /// The folder of a month, such as 2026/12. In the usual calendar and digits whatever the phone is set to, so that
    /// the folders on the PC stay in order.
    public static func month(of date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d/%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The PC finds a file of an offer by its name alone, so no name may appear twice in one, whatever its case.
    public static func uniqueInOffer(_ names: [String]) -> [String] {
        var used: Set<String> = []
        return names.map { name in
            let ext = (name as NSString).pathExtension
            let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
            var candidate = name
            var n = 2
            while !used.insert(candidate.lowercased()).inserted {
                candidate = "\(base) (\(n))" + (ext.isEmpty ? "" : ".\(ext)")
                n += 1
            }
            return candidate
        }
    }
}
