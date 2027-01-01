import Foundation

/// Folders in the App Group container, which the share extension can read as well.
enum SharedPaths {
    static let group = "group.app.localflow.ios"

    /// What was shared with LocalFlow and is not on the computer yet.
    static var inbox: URL { container.appending(path: "inbox") }

    /// The language chosen for the app, if there is one. iOS gives the share sheet that of the phone.
    static var language: URL { container.appending(path: "language.txt") }

    static var container: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? URL.applicationSupportDirectory
    }
}
