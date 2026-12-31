import SwiftUI

// The look of LocalFlow on Windows (renderer/style.css): its greys are in the asset catalog, the colour people choose in Look.swift, its shapes here.

/// White box with a title, and maybe one small action beside the title.
struct Card<Content: View>: View {
    private let title: LocalizedStringKey?
    private let action: CardAction?
    private let content: Content

    init(_ title: LocalizedStringKey? = nil, action: CardAction? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.action = action
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                Beside {
                    Text(title).font(.headline).foregroundStyle(Color(.ink)).accessibilityAddTraits(.isHeader).frame(maxWidth: .infinity, alignment: .leading)
                    if let action {
                        // easy to hit, without making the header higher
                        Button(action: action.run) { Text(action.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color(.muted)).contentShape(Rectangle().inset(by: -13)) }
                    }
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.surface), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color(.line)) }
        .shadow(color: .black.opacity(0.05), radius: 10, y: 5)
    }
}

struct CardAction {
    let title: LocalizedStringKey
    let run: () -> Void
    init(_ title: LocalizedStringKey, run: @escaping () -> Void) { self.title = title; self.run = run }
}

/// Side by side, and one under the other when the text is very large.
struct Beside<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }
    }
}

/// Everything on a screen, on the ground of the Windows app.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 16) { content }.padding(16)
        }
        .background(Color(.ground))
    }
}

/// The card in the chosen colour at the top.
struct Hero<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.layoutDirection) private var direction
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .foregroundStyle(.white)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    LinearGradient(stops: [.init(color: look.color(.deep), location: 0), .init(color: look.color(.main), location: 0.55), .init(color: look.color(.bright), location: 1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [.white.opacity(0.22), .clear], center: UnitPoint(x: direction == .rightToLeft ? 0.05 : 0.95, y: 0.05), startRadius: 0, endRadius: 130)
                }
            }
            .clipShape(.rect(cornerRadius: 16))
    }
}

/// White with text in the chosen colour, for the one main action on the hero card.
struct HeroButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) { Label(title, systemImage: systemImage) }
            .buttonStyle(Filled(ground: .white, text: .brand(.main)))
    }
}

struct PrimaryButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String?
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
        }
        .buttonStyle(Filled(ground: BrandGradient(from: .fill, to: .fillEnd), text: .white))
    }
}

/// White or dark like the card, with a line around it.
struct SecondaryButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let role: ButtonRole?
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) { Label(title, systemImage: systemImage) }
            .buttonStyle(Filled(ground: Color(.surface), text: role == .destructive ? Color(.badInk) : Color(.ink), line: Color(.line)))
    }
}

private struct Filled<Ground: ShapeStyle, Ink: ShapeStyle>: ButtonStyle {
    let ground: Ground
    let text: Ink
    var line = Color.clear
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(text)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(ground, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(line) }
            .contentShape(.rect(cornerRadius: 12))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }
}

/// The small coloured words beside a transfer.
struct Chip: View {
    enum Kind {
        case good, bad, active, off
        var colors: (text: AnyShapeStyle, ground: AnyShapeStyle) {
            switch self {
            case .good: (AnyShapeStyle(Color(.goodInk)), AnyShapeStyle(Color(.goodSoft)))
            case .bad: (AnyShapeStyle(Color(.badInk)), AnyShapeStyle(Color(.badSoft)))
            case .active: (AnyShapeStyle(.brand(.accent)), AnyShapeStyle(.brand(.soft)))
            case .off: (AnyShapeStyle(Color(.muted)), AnyShapeStyle(Color(.surfaceSoft)))
            }
        }
    }
    let text: LocalizedStringResource
    let kind: Kind

    init(_ text: LocalizedStringResource, _ kind: Kind) { self.text = text; self.kind = kind }

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .foregroundStyle(kind.colors.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(kind.colors.ground, in: .capsule)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A box for something to know or to do.
struct Note: View {
    enum Kind { case info, warning }
    let text: LocalizedStringResource
    let kind: Kind

    init(_ text: LocalizedStringResource, _ kind: Kind = .info) { self.text = text; self.kind = kind }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Color(.ink))
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(kind == .info ? AnyShapeStyle(.brand(.soft)) : AnyShapeStyle(Color(.warnSoft)), in: .rect(cornerRadius: 12))
    }
}

/// The rounded square at the start of a row.
struct Avatar: View {
    let systemImage: String
    var kind = Chip.Kind.active

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(kind.colors.text)
            .frame(width: 42, height: 42)
            .background(kind.colors.ground, in: .rect(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

/// How far something is, from 0 to 1.
struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Color(.surfaceSoft))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(BrandGradient(from: .accent, to: .accentEnd, start: .leading, end: .trailing))
                        .frame(width: space.size.width * min(max(value, 0), 1))
                }
                .clipShape(.capsule)
        }
        .frame(height: 8)
        .accessibilityRepresentation { ProgressView(value: min(max(value, 0), 1)) }
    }
}

/// The mark and the name, as at the top of the Windows app.
struct BrandName: View {
    /// On the chosen colour, where the name is white.
    var isOnColor = false

    var body: some View {
        HStack(spacing: 10) {
            Arrows()
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .frame(width: 18, height: 18)
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: 30, height: 30)
                .background(isOnColor ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(BrandGradient(from: .fill, to: .fillEnd)), in: .rect(cornerRadius: 9))
            Text(verbatim: "LocalFlow").font(.headline.weight(.heavy)).foregroundStyle(isOnColor ? .white : Color(.ink))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "LocalFlow"))
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Apple's own form on the ground of the Windows app.
    func onBrandGround() -> some View { scrollContentBackground(.hidden).background(Color(.ground)) }
}
