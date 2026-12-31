import SwiftUI

/// The opening scene of LocalFlow on Windows (renderer/index.html, #splash), for the phone.
struct SplashView: View {
    /// As long as on Windows.
    static let seconds = 1.9
    var done: () -> Void
    @State private var isIn = false
    @State private var isFull = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @ScaledMetric(relativeTo: .title) private var tile = 210.0

    var body: some View {
        ZStack {
            ground
            // One column, so that large text pushes and never covers.
            VStack(spacing: 2) {
                Spacer()
                VStack(spacing: 30) {
                    VStack(spacing: 12) {
                        Image(.zigZag).resizable().scaledToFit().frame(height: min(tile, 260) * 0.6)
                        Text(verbatim: "LocalFlow").font(.system(size: 30, weight: .heavy)).foregroundStyle(Color(red: 0.4, green: 0.125, blue: 0.196))
                    }
                    .frame(width: min(tile, 260), height: min(tile, 260))
                    .background(.white, in: .rect(cornerRadius: 42))
                    .padding(12)
                    .background(.white.opacity(0.04), in: .rect(cornerRadius: 54))
                    .overlay { RoundedRectangle(cornerRadius: 54).strokeBorder(.white.opacity(0.08), lineWidth: 2) }
                    .shadow(color: .black.opacity(0.45), radius: 35, y: 30)
                    Text("Your photos and videos, from iPhone to computer")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 24)
                }
                .scaleEffect(isIn || reducesMotion ? 1 : 0.94)
                .opacity(isIn ? 1 : 0)
                Spacer()
                Group {
                    Capsule().fill(.white.opacity(0.18)).frame(width: 220, height: 5)
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: isFull ? 220 : 0) }
                        .clipShape(.capsule)
                        .padding(.bottom, 12)
                    Text(verbatim: "صنع بواسطة إبراهيم المهدي")
                    Text(verbatim: "Made by Ibrahim Elmahdy")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.bottom, 20)
        }
        .foregroundStyle(.white)
        .contentShape(.rect)
        .onTapGesture(perform: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "LocalFlow"))
        .task {
            withAnimation(reducesMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7)) { isIn = true }
            withAnimation(reducesMotion ? nil : .easeInOut(duration: Self.seconds)) { isFull = true }
            try? await Task.sleep(for: .seconds(reducesMotion ? 0.6 : Self.seconds))
            done()
        }
    }

    private var ground: some View {
        GeometryReader { space in
            let size = max(space.size.width, space.size.height)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.149, green: 0.165, blue: 0.208), Color(.splashGround), Color(red: 0.086, green: 0.102, blue: 0.149)], startPoint: .topLeading, endPoint: .bottom)
                RadialGradient(colors: [.white.opacity(0.08), .clear], center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: size * 0.6)
                RadialGradient(colors: [Color(red: 0.549, green: 0.188, blue: 0.286).opacity(0.6), .clear], center: UnitPoint(x: 0, y: 1), startRadius: 0, endRadius: size * 0.6)
                Arrows().stroke(.white.opacity(0.06), style: StrokeStyle(lineWidth: 28, lineCap: .round, lineJoin: .round)).frame(width: 260, height: 260).offset(x: -40, y: 40)
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .ignoresSafeArea()
    }
}

/// The two arrows of the mark, on a field of 24.
struct Arrows: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x / 24 * rect.width, y: rect.minY + y / 24 * rect.height) }
        var path = Path()
        path.addLines([p(4, 8), p(18, 8), p(14, 4)])
        path.addLines([p(20, 16), p(6, 16), p(10, 20)])
        return path
    }
}
