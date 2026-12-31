import LocalFlowCore
import SwiftUI

struct RootView: View {
    @State private var app = AppModel()

    var body: some View {
        #if DEBUG
        if let screen = UserDefaults.standard.string(forKey: "lfScreen") { ScreenGallery(screen: screen).environment(app) } else { opening }
        #else
        opening
        #endif
    }

    @State private var isOpening = true

    private var opening: some View {
        ZStack {
            content
            if isOpening { SplashView { withAnimation(.easeInOut(duration: 0.45)) { isOpening = false } }.zIndex(1).transition(.opacity) }
        }
    }

    @ViewBuilder private var content: some View {
        if let pairing = app.pairing, let send = app.send {
            if app.showsAcceptHint {
                AcceptHintView { app.showsAcceptHint = false }
            } else {
                HomeView(pairing: pairing, send: send)
                    .environment(app)
            }
        } else {
            ConnectView().environment(app)
        }
    }
}

struct HomeView: View {
    let pairing: Pairing
    let send: SendModel
    @State private var showsSettings = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            SendScreen(model: send, pcName: pairing.pcName)
                .toolbar { Button("Settings", systemImage: "gearshape") { showsSettings = true } }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .onChange(of: phase) { if phase == .background { send.save() } }
    }
}

#if DEBUG
/// Screens with fixed contents for the screenshots CI takes: -lfScreen <name>
private struct ScreenGallery: View {
    let screen: String

    var body: some View {
        switch screen {
        case "connect": ConnectView()
        case "hint": AcceptHintView {}
        case "settings": SettingsView()
        case "splash": SplashView {}
        default: NavigationStack { HomeContent(progress: progress, photos: photos, isOnline: screen != "home-offline", failed: failed, current: current, lastSent: screen == "home-first" ? nil : last, pcName: "DESKTOP-ONE").toolbar { Button("Settings", systemImage: "gearshape") {} } }
        }
    }

    private var progress: SendProgress {
        var p = SendProgress()
        guard !screen.hasPrefix("home") else { return p }
        p.total = 1000; p.prepared = 640; p.sent = 212; p.bytesSent = 1_240_000_000; p.bytesTotal = 6_800_000_000
        switch screen {
        case "send-approval": p.phase = .waitingForApproval
        case "send-no-answer": p.phase = .stopped(.noAnswer)
        case "send-reselect": p.phase = .stopped(.relaunched); p.total = 600; p.needsReselect = 388
        case "send-done": p.phase = .finished; p.sent = 1000; p.bytesSent = 6_800_000_000
        case "send-cloud": p.phase = .sending; p.sent = 850; p.prepared = 862; p.late = 138; p.bytesSent = 6_100_000_000
        case "send-failed": p.phase = .finished; p.total = 214; p.failed = 2
        default: p.phase = .sending
        }
        return p
    }

    private var photos: PhotoCounts {
        switch screen {
        case "home-first": .notAsked
        case "home-refused": .refused
        case "home-looking": .looking(3200)
        case "home-done": .known({ var s = scan; s.notSent = []; s.photosNotSent = 0; return s }())
        default: .known(scan)
        }
    }

    private var scan: PhotoLibrary.Scan {
        var s = PhotoLibrary.Scan()
        s.photos = 12_480; s.photosNotSent = 1240
        s.all = [SendItem(batch: UUID(), name: "a", size: 96_400_000_000)]; s.notSent = [SendItem(batch: UUID(), name: "a", size: 6_800_000_000)]
        return s
    }

    private var last: LastSent? { LastSent(count: 1000, date: Date() - 7200) }
    private func item(_ name: String, _ size: Int64) -> SendItem { var i = SendItem(batch: UUID()); i.name = name; i.size = size; return i }
    private var failed: [SendItem] { screen == "send-failed" ? [item("IMG_0098.MOV", 0), item("IMG_0099.HEIC", 0)] : [] }
    private var current: [SendItem] { screen == "send-running" ? [item("IMG_0412.HEIC", 2_400_000), item("IMG_0413.HEIC", 1_900_000), item("IMG_0414.MOV", 184_000_000)] : [] }
}
#endif
