import SwiftUI

/// The home page: the phone and the computer on the chosen colour, and a sheet over it with everything else.
struct BridgePage<Sky: View, Content: View>: View {
    @ViewBuilder let sky: Sky
    @ViewBuilder let content: Content
    @Environment(\.look) private var look

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 8) { sky }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 22 + Self.corner)
                    .frame(maxWidth: .infinity)
                    .background {
                        // the colour goes on above, for when the page is pulled down
                        VStack(spacing: 0) {
                            Rectangle().fill(.brand(.deep)).frame(height: Self.above)
                            Aura()
                        }
                        .padding(.top, -Self.above)
                    }
                VStack(spacing: 16) { content }
                    .padding(16)
                    .padding(.top, 6)
                    .background(Color(.ground), in: UnevenRoundedRectangle(topLeadingRadius: Self.corner, topTrailingRadius: Self.corner))
                    .padding(.top, -Self.corner)
            }
        }
        .background(Color(.ground))
        .toolbarBackground(look.color(.deep), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private static var corner: CGFloat { 28 }
    private static var above: CGFloat { 600 }
}

/// Draws again and again while it can be seen and motion is welcome. Else it stands still where it was.
struct Moving<Content: View>: View {
    var every = 1.0 / 30
    @ViewBuilder let content: (_ seconds: Double) -> Content
    @State private var isShown = false
    @State private var isOnScreen = true
    @State private var isPhoneTired = Self.isPhoneTired
    @State private var runs = false
    @State private var start = Date()
    @State private var reached = 0.0
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.animation(minimumInterval: every, paused: !runs)) { time in
            content(runs ? max(time.date.timeIntervalSince(start), 0) : reached)
        }
        .onScrollVisibilityChange(threshold: 0.01) { isOnScreen = $0 }
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in isPhoneTired = Self.isPhoneTired }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: DispatchQueue.main)) { _ in isPhoneTired = Self.isPhoneTired }
        .onChange(of: isShown && isOnScreen && !isPhoneTired && !reducesMotion && phase == .active, initial: true) { _, mayRun in
            if mayRun { start = Date() - reached } else if runs { reached = Date().timeIntervalSince(start) }
            runs = mayRun
        }
    }

    /// Saving power, or hot.
    private static var isPhoneTired: Bool {
        let phone = ProcessInfo.processInfo
        return phone.isLowPowerModeEnabled || phone.thermalState == .serious || phone.thermalState == .critical
    }
}

/// The chosen colour, slowly on the move. Never lighter than `bright`, so that white can be read on it.
struct Aura: View {
    @Environment(\.look) private var look

    var body: some View {
        Moving(every: 1.0 / 10) { t in // slow enough for that
            ZStack {
                LinearGradient(stops: [.init(color: look.color(.deep), location: 0), .init(color: look.color(.main), location: 0.6)], startPoint: .top, endPoint: .bottom)
                light(.bright, x: 0.75 + 0.3 * sin(t / 5), y: 0.65 + 0.2 * cos(t / 7))
                light(.deep, x: 0.15 + 0.25 * cos(t / 8), y: 0.95 + 0.15 * sin(t / 6))
                // no edge under the bar
                LinearGradient(stops: [.init(color: look.color(.deep), location: 0), .init(color: look.color(.deep).opacity(0), location: 0.45)], startPoint: .top, endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
    }

    private func light(_ part: Brand.Part, x: Double, y: Double) -> some View {
        RadialGradient(colors: [look.color(part), look.color(part).opacity(0)], center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: 230)
    }
}

/// The phone, the computer, and the photos on their way from one to the other.
struct Bridge: View {
    /// How much of the way is done, from 0 to 1.
    let fraction: Double
    let isSending: Bool
    let isAway: Bool
    /// Everything is on the computer.
    let isDone: Bool
    @State private var arrivals = 0
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let isMirrored = direction == .rightToLeft
        ZStack {
            ZStack {
                Arc(isMirrored: isMirrored).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 8]))
                Arc(isMirrored: isMirrored).trim(from: 0, to: isDone ? 1 : fraction).stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .animation(.easeOut(duration: 0.6), value: fraction)
                if isSending {
                    GeometryReader { space in
                        Moving { t in
                            ZStack {
                                ForEach(0..<3, id: \.self) { i in photo(at: (t / 2.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1), in: space.size, isMirrored: isMirrored) }
                            }
                            .frame(width: space.size.width, height: space.size.height)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: isSending)
            .environment(\.layoutDirection, .leftToRight) // mirrored here, and not by SwiftUI once more
            HStack {
                device("iphone")
                Spacer()
                device(isDone ? "checkmark" : "laptopcomputer").opacity(isAway ? 0.5 : 1)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            Confetti(trigger: arrivals)
        }
        .frame(maxWidth: 320)
        .frame(height: 112)
        .accessibilityHidden(true)
        .onChange(of: isDone) { if isDone, !reducesMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled { arrivals += 1 } }
    }

    private func device(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 28))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: Arc.device, height: Arc.device)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.25)) }
    }

    /// Fades in at the phone and out at the computer.
    private func photo(at way: Double, in size: CGSize, isMirrored: Bool) -> some View {
        let nearness = min(1, min(way, 1 - way) / 0.12)
        return Image(systemName: "photo")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.brand(.main))
            .frame(width: 26, height: 26)
            .background(.white, in: .rect(cornerRadius: 8))
            .scaleEffect(0.5 + 0.5 * nearness)
            .opacity(nearness)
            .position(Arc.point(way, in: size, isMirrored: isMirrored))
    }
}

/// From the phone up and over to the computer.
private struct Arc: Shape {
    static let device: CGFloat = 64
    let isMirrored: Bool

    func path(in rect: CGRect) -> Path {
        let (from, over, to) = Self.ends(in: rect.size, isMirrored: isMirrored)
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: over)
        return path
    }

    static func point(_ way: Double, in size: CGSize, isMirrored: Bool) -> CGPoint {
        let (from, over, to) = ends(in: size, isMirrored: isMirrored)
        func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat) -> CGFloat { (1 - way) * (1 - way) * a + 2 * way * (1 - way) * b + way * way * c }
        return CGPoint(x: mix(from.x, over.x, to.x), y: mix(from.y, over.y, to.y))
    }

    private static func ends(in size: CGSize, isMirrored: Bool) -> (CGPoint, CGPoint, CGPoint) {
        let y = size.height - device * 0.7
        let phone = CGPoint(x: device + 6, y: y), computer = CGPoint(x: size.width - device - 6, y: y)
        return (isMirrored ? computer : phone, CGPoint(x: size.width / 2, y: -36), isMirrored ? phone : computer)
    }
}

private let confettiColors: [Color] = [.white, Color(red: 1, green: 0.85, blue: 0.54), Color(red: 0.49, green: 0.94, blue: 0.68)]

/// Once, when the last file arrived.
private struct Confetti: View {
    let trigger: Int

    var body: some View {
        Color.clear
            .keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, time in
                view.overlay {
                    if time < 1 {
                        ForEach(0..<18, id: \.self) { i in
                            let angle = Double(i) / 18 * 2 * .pi, reach = Double(80 + i % 3 * 35) * time
                            RoundedRectangle(cornerRadius: 2)
                                .fill(confettiColors[i % 3])
                                .frame(width: 8, height: 8)
                                .rotationEffect(.degrees(Double(i * 50) * time))
                                .offset(x: cos(angle) * reach, y: sin(angle) * reach * 0.8)
                                .opacity(1 - time)
                        }
                    }
                }
            } keyframes: { _ in
                MoveKeyframe(0.0)
                CubicKeyframe(1.0, duration: 1.4)
            }
            .allowsHitTesting(false)
    }
}
