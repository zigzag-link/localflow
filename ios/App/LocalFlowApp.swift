import SwiftUI

@main
struct LocalFlowApp: App {
    /// Kept here, not in RootView: iOS makes that view again at any time, and each time a second model would be made.
    /// It is never on the screen, but it would take the files from the computer.
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup { RootView(app: app) }
    }
}
