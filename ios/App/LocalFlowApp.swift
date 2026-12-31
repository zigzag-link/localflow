import SwiftUI

@main
struct LocalFlowApp: App {
    @UIApplicationDelegateAdaptor private var delegate: LabAppDelegate

    var body: some Scene {
        WindowGroup { RootView() }
    }
}
