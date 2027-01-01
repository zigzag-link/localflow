import LocalFlowCore
import SwiftUI

struct RootView: View {
    let app: AppModel
    @AppStorage(Look.key) private var look = Look.wine
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        screen
            .environment(\.look, look)
            .tint(look.color(.accent))
            .background { WindowLook(look: look, appearance: appearance) }
    }

    @ViewBuilder private var screen: some View {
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
        // a subscription may have ended or been canceled in the meantime
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in Task { await app.shop.refresh() } }
    }

    @ViewBuilder private var content: some View {
        if let pairing = app.pairing, let send = app.send, let receive = app.receive {
            if app.showsAcceptHint {
                AcceptHintView { app.showsAcceptHint = false }
            } else {
                HomeView(pairing: pairing, send: send, receive: receive)
                    .environment(app)
            }
        } else {
            ConnectView().environment(app)
        }
    }
}

enum AppPage { case home, receive, transfers, plans, settings }

/// The pages of the Windows app's sidebar that exist on the phone so far, and the plans.
struct MainTabs<Home: View, Receive: View, Transfers: View, Plans: View, Settings: View>: View {
    @Binding var page: AppPage
    /// Files on their way now.
    let live: Int
    /// Files that came and were not looked at yet.
    let new: Int
    @ViewBuilder let home: Home
    @ViewBuilder let receive: Receive
    @ViewBuilder let transfers: Transfers
    @ViewBuilder let plans: Plans
    @ViewBuilder let settings: Settings

    var body: some View {
        TabView(selection: $page) {
            Tab("Home", systemImage: "house", value: AppPage.home) { NavigationStack { home } }
            Tab("Receive", systemImage: "arrow.down.to.line", value: AppPage.receive) { NavigationStack { receive } }
                .badge(new)
            Tab("Transfers", systemImage: "arrow.up.arrow.down", value: AppPage.transfers) { NavigationStack { transfers } }
                .badge(live)
            Tab("Subscription", systemImage: "infinity", value: AppPage.plans) { NavigationStack { plans } }
            Tab("Settings", systemImage: "gearshape", value: AppPage.settings) { NavigationStack { settings } }
        }
    }
}

struct HomeView: View {
    let pairing: Pairing
    let send: SendModel
    let receive: ReceiveModel
    @State private var page = AppPage.home
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        MainTabs(page: $page, live: send.current.count, new: receive.unseen) {
            SendScreen(model: send, shop: app.shop, pcName: pairing.pcName, showTransfers: { page = .transfers }, showPlans: { page = .plans })
        } receive: {
            ReceiveScreen(model: receive, isOnline: send.isOnline)
        } transfers: {
            TransfersContent(progress: send.progress, current: send.current, failed: send.failed, history: send.history.sends, pcName: pairing.pcName, speed: send.speed, secondsLeft: send.secondsLeft,
                             stop: send.stop, retry: send.retry, clearHistory: send.clearHistory)
        } plans: {
            Paywall(shop: app.shop, freeLeft: app.shop.free.left)
        } settings: {
            SettingsContent(pcName: pairing.pcName, phoneName: pairing.phoneName, isOnline: send.isOnline, newer: app.updates.newer, updates: app.updates.state, checkForUpdate: { Task { await app.updates.check() } }, disconnect: app.disconnect)
        }
        .onChange(of: page, initial: true) { receive.isShown = page == .receive }
        .sensoryFeedback(.success, trigger: receive.batches)
        .onChange(of: phase) { if phase == .background { send.save() } }
        .sensoryFeedback(trigger: send.progress.phase) { _, new in
            switch new {
            case .finished: send.progress.isComplete ? .success : .warning
            case .stopped(.declined), .stopped(.noAnswer), .stopped(.noSpace), .stopped(.unreachable): .warning
            default: nil
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            if send.progress.phase == .idle { send.lookAgain() }
            await send.takeShared()
            await app.updates.checkDaily()
        }
        .task(id: phase) { if phase == .active { await send.watchTheComputer() } }
    }
}

#if DEBUG
/// Screens with fixed contents for the screenshots CI takes: -lfScreen <name>, or <name>-scrolled for the end of the page
private struct ScreenGallery: View {
    let screen: String
    private let isScrolled: Bool
    @State private var page: AppPage

    init(screen: String) {
        isScrolled = screen.hasSuffix("-scrolled")
        self.screen = screen.replacing("-scrolled", with: "")
        _page = State(initialValue: screen.hasPrefix("transfers") ? .transfers : screen.hasPrefix("receive") ? .receive : screen.hasPrefix("tab-plans") ? .plans : screen.hasPrefix("settings") ? .settings : .home)
    }

    var body: some View {
        switch screen {
        case "connect": ConnectView()
        case "code": NavigationStack { CodeEntryView(address: PCAddress(host: "192.168.1.5", port: 53318), scanned: nil) }
        case "hint": AcceptHintView {}
        case "splash": SplashView {}
        case "pick-albums": AlbumsSheet(albums: (UserDefaults.standard.string(forKey: "lfAlbums")?.components(separatedBy: "|") ?? ["Favorites", "Videos", "Screenshots", "Family", "رحلة أسوان", "Work"]).enumerated().map { .init(id: "\($0)", name: $1, count: [96, 1204, 3310, 412, 87, 1][$0], cover: "1") }, chosen: ["1", "4"]) { _ in }
        case "pick-albums-none": AlbumsSheet(albums: []) { _ in }
        case "plans": NavigationStack { PaywallContent(offers: offers, freeLeft: 640, limit: 1000, chosen: 1240, close: {}) }
        case "plans-files": NavigationStack { PaywallContent(offers: offers, freeLeft: 0, limit: 1000, chosen: 12, others: 5, close: {}) }
        case "plans-none": NavigationStack { PaywallContent(offers: [], freeLeft: 0, limit: 1000, close: {}) }
        case "pick-number": NumberSheet { _ in }
        default:
            MainTabs(page: $page, live: current.count, new: screen == "home-choose" ? 3 : 0) {
                AnyView(HomeContent(progress: progress, photos: photos, isOnline: !["home-offline", "send-lost"].contains(screen), failed: failed, current: current, history: history, pcName: "DESKTOP-ONE",
                                    speed: speed, secondsLeft: secondsLeft, leftOut: screen == "send-part" ? 600 : 0, freeLeft: screen == "home" ? nil : screen == "home-albums-done" ? 0 : 640, goesOnByItself: screen == "send-lost", isListing: screen == "home-files", foundNothing: screen == "home-nothing",
                                    shared: screen == "home-shared" ? [item("Contract.pdf", 1_400_000), item("IMG_2041.HEIC", 2_300_000)] : [], sharedWaits: screen == "send-failed", newer: screen == "home-shared" ? StoreVersion(version: "1.2", appID: 1) : nil, asksToSendAll: screen == "home-again"))
            } receive: {
                AnyView(ReceiveContent(state: received, isOnline: screen != "receive-offline", playing: screen == "receive-playing" ? .init(id: Self.received[2].id, name: Self.received[2].name, isPlaying: true, time: 754, duration: 3120) : nil))
            } transfers: {
                AnyView(TransfersContent(progress: progress, current: current, failed: failed, history: history, pcName: "DESKTOP-ONE", speed: speed, secondsLeft: secondsLeft))
            } plans: {
                AnyView(PaywallContent(offers: offers, freeLeft: 640, limit: 1000, isPaid: screen != "tab-plans", plans: screen == "tab-plans-paid" ? [.year] : screen == "tab-plans-both" ? [.year, .lifetime] : []))
            } settings: {
                AnyView(SettingsContent(pcName: "DESKTOP-ONE", phoneName: "iPhone", isOnline: true, newer: screen == "settings-update" ? StoreVersion(version: "1.2", appID: 1) : nil, updates: screen == "settings-update" ? .noAnswer : .newest, disconnect: {}))
            }
            .defaultScrollAnchor(isScrolled ? .bottom : nil)
        }
    }

    /// Made-up prices, unless -lfPrices gives them: "month|year|for life"
    private let offers = zip(Plan.allCases, UserDefaults.standard.string(forKey: "lfPrices")?.components(separatedBy: "|") ?? ["$1.00", "$2.00", "$3.00"]).map { PlanOffer(plan: $0, price: $1) }

    private var progress: SendProgress {
        var p = SendProgress()
        guard !screen.hasPrefix("home"), screen != "transfers-empty" else { return p }
        p.total = 1000; p.prepared = 640; p.sent = 212; p.bytesSent = 1_240_000_000; p.bytesTotal = 6_800_000_000
        switch screen {
        case "send-approval": p.phase = .waitingForApproval
        case "send-no-answer": p.phase = .stopped(.noAnswer)
        case "send-lost": p.phase = .stopped(.unreachable)
        case "send-reselect": p.phase = .stopped(.relaunched); p.total = 600; p.needsReselect = 388
        case "send-leftover": p.phase = .finished; p.total = 597; p.needsReselect = 388; p.canceled = 3; p.sent = 209; p.prepared = 209
        case "send-done", "send-part": p.phase = .finished; p.sent = 1000; p.bytesSent = 6_800_000_000
        case "send-cloud": p.phase = .sending; p.sent = 850; p.prepared = 862; p.late = 138; p.bytesSent = 6_100_000_000
        case "send-files": p.phase = .sending; p.total = 48; p.prepared = 48; p.sent = 31; p.bytesSent = 214_000_000; p.bytesTotal = 386_000_000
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
        case "home-choose", "home-files", "home-nothing", "home-shared": .ready(isLimited: false)
        case "home-next": .known({ var s = scan(.newest(1000)); s.photosNotSent = 1000; return s }())
        case "home-albums-done": .known({ var s = scan(.albums(["1"])); s.notSent = []; s.photosNotSent = 0; s.newest = []; s.photos = 312; return s }())
        case "home-done": .known({ var s = scan(); s.notSent = []; s.photosNotSent = 0; s.newest = []; return s }())
        case "home-limited": .known({ var s = scan(); s.notSent = []; s.photosNotSent = 0; s.newest = []; s.photos = 48; s.isLimited = true; return s }())
        default: .known(scan())
        }
    }

    private func scan(_ choice: PhotoChoice = .all) -> PhotoScan {
        var s = PhotoScan(choice)
        s.photos = 12_480; s.photosNotSent = 1240
        s.all = [SendItem(batch: UUID(), name: "a", size: 96_400_000_000)]; s.notSent = [SendItem(batch: UUID(), name: "a", size: 6_800_000_000)]
        s.newest = Self.samples
        return s
    }

    /// Stand-ins: the simulator does not let the app see its photos, so the icon shows instead.
    private static let samples = ["1", "2", "3", "4", "5"]

    /// Pictures for the App Store promise no speed: -lfStore YES
    private let isStore = UserDefaults.standard.bool(forKey: "lfStore")
    private var speed: Double? { progress.phase == .sending && !isStore ? 24_000_000 : nil }
    private var secondsLeft: Double? { progress.phase == .sending && !isStore ? 232 : nil }
    private var history: [PastSend] {
        func past(_ hours: Double, _ sent: Int, _ bytes: Int64, failed: Int = 0, _ outcome: PastSend.Outcome = .done) -> PastSend {
            PastSend(id: UUID(), date: Date() - hours * 3600, pcName: "DESKTOP-ONE", sent: sent, failed: failed, bytes: bytes, outcome: outcome)
        }
        return ["home-first", "transfers-empty"].contains(screen) ? [] : [past(2, 1000, 6_800_000_000), past(27, 212, 1_240_000_000, failed: isStore ? 0 : 2), past(75, 64, 310_000_000, isStore ? .done : .canceled), past(200, 1, 2_400_000)]
    }
    private static let received: [ReceivedItem] = {
        func came(_ minutes: Double, _ name: String, _ size: Int64, _ target: SaveTarget = .files, _ detour: Saved.Detour? = nil) -> ReceivedItem {
            ReceivedItem(name: name, size: size, time: Date() - minutes * 60, target: target, fileName: target == .files ? name : nil, detour: detour)
        }
        return [came(1, "IMG_2041.jpg", 3_400_000, .photos), came(1, "holiday.mov", 184_000_000, .photos), came(3, "محاضرة 4.mp3", 48_000_000), came(65, "Invoice 2027-01 final version for the accountant.pdf", 820_000), came(300, "clip.mp4", 96_000_000, .files, .refused), came(2900, "scan.png", 1_200_000, .files, .noAccess)]
    }()
    private var received: ReceiveState {
        var s = ReceiveState()
        guard !["receive-empty", "receive-offline"].contains(screen) else { return s }
        s.items = Self.received
        if isStore { // what it looks like when all goes well
            let came: [(name: String, size: Int64)] = [("IMG_2041.jpg", 3_400_000), ("IMG_2040.MOV", 184_000_000), ("Report 2026.pdf", 2_400_000), ("Interview.mp3", 48_000_000), ("Budget.xlsx", 320_000)]
            s.items = came.enumerated().map { place, file in
                let target = Kinds.target(for: file.name)
                return ReceivedItem(name: file.name, size: file.size, time: Date() - Double(place * place * 1500 + 60), target: target, fileName: target == .files ? file.name : nil)
            }
            s.current = [Incoming(id: "1", name: "IMG_2043.MOV", size: 1_240_000_000, received: 540_000_000), Incoming(id: "2", name: "IMG_2042.jpg", size: 3_100_000, received: 2_600_000)]
            s.waiting = 12
            return s
        }
        if screen == "receive" {
            s.current = [Incoming(id: "1", name: "Aswan trip.mp4", size: 1_240_000_000, received: 540_000_000), Incoming(id: "2", name: "IMG_2042.jpg", size: 3_100_000, received: 2_600_000)]
            s.waiting = 12
            s.failed = [NotReceived(id: "3", name: "movie.mkv", reason: .phoneFull), NotReceived(id: "4", name: "old notes.docx", reason: .gone), NotReceived(id: "5", name: "data.bin", reason: .other)]
        }
        return s
    }
    private func item(_ name: String, _ size: Int64, _ sample: Int = 0) -> SendItem { SendItem(batch: UUID(), assetID: Self.samples.indices.contains(sample) ? Self.samples[sample] : nil, name: name, size: size) }
    private var failed: [SendItem] { ["send-failed", "transfers"].contains(screen) ? [item("IMG_0098.MOV", 0), item("IMG_0099.HEIC", 0)] : [] }
    private var current: [Upload] {
        guard ["send-running", "send-files", "transfers"].contains(screen) else { return [] }
        if screen == "send-files" {
            let files: [(name: String, size: Int64, sent: Int64)] = [("Report 2026.pdf", 2_400_000, 1_900_000), ("Budget.xlsx", 320_000, 120_000), ("Interview.mp3", 48_000_000, 21_000_000)]
            return files.map {
                var file = item($0.name, $0.size)
                file.pick = Pick(root: UUID(), path: "")
                return Upload(item: file, sent: $0.sent)
            }
        }
        var report = item("Report 2026.pdf", 2_400_000)
        report.pick = Pick(root: UUID(), path: "")
        return [Upload(item: screen == "transfers" ? report : item("IMG_0412.HEIC", 2_400_000), sent: 1_900_000), Upload(item: item("IMG_0413.HEIC", 1_900_000, 1), sent: 400_000), Upload(item: item("IMG_0414.MOV", 184_000_000, 2), sent: 96_000_000)]
    }
}
#endif
