import Foundation

/// Folders in the App Group container, which the share extension can read as well.
enum SharedPaths {
    static let group = "group.app.localflow.ios"

    static var container: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? URL.applicationSupportDirectory
    }
}
