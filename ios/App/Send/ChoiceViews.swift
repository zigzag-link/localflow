import LocalFlowCore
import SwiftUI

/// One way to choose what is sent.
struct WayTile: View {
    private let title: LocalizedStringKey
    private let detail: LocalizedStringKey
    private let systemImage: String
    private let action: () -> Void

    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Avatar(systemImage: systemImage).padding(.bottom, 6)
                Text(title).font(.headline).foregroundStyle(Color(.ink))
                Text(detail).font(.footnote).foregroundStyle(Color(.muted))
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(.surface), in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color(.line)) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(Sinking())
    }

    /// Gives way under the finger.
    private struct Sinking: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reducesMotion
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(configuration.isPressed && !reducesMotion ? 0.96 : 1)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
        }
    }
}

struct AlbumsSheet: View {
    /// nil until they were read.
    @State var albums: [PhotoLibrary.Album]?
    @State var chosen: Set<String> = []
    let done: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let albums {
                    if albums.isEmpty {
                        ContentUnavailableView("No albums", systemImage: "rectangle.stack", description: Text("There are no albums with photos, or LocalFlow may only see some of your photos."))
                    } else { List(albums, rowContent: row) }
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .onBrandGround()
            .safeAreaInset(edge: .bottom) {
                PrimaryButton("Continue") {
                    done((albums ?? []).map(\.id).filter(chosen.contains))
                    dismiss()
                }
                .disabled(chosen.isEmpty)
                .padding(16)
                .background(Color(.ground))
            }
            .navigationTitle("Albums")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { if albums == nil { albums = await PhotoLibrary.albums() } }
    }

    private func row(_ album: PhotoLibrary.Album) -> some View {
        let isChosen = chosen.contains(album.id)
        return Button { chosen.formSymmetricDifference([album.id]) } label: {
            HStack(spacing: 12) {
                PhotoThumb(assetID: album.cover).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: album.name).font(.headline).foregroundStyle(Color(.ink))
                    Text(album.count, format: .number).font(.footnote).foregroundStyle(Color(.muted))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.muted)))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .listRowBackground(Color(.surface))
    }
}

struct NumberSheet: View {
    @State private var typed = 1000.formatted(.number.grouping(.never))
    let done: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page {
                Card("How many?") {
                    TextField("Number", text: $typed)
                        .keyboardType(.numberPad)
                        .font(.title.bold())
                        .monospacedDigit()
                        .foregroundStyle(Color(.ink))
                        .padding(14)
                        .background(Color(.surfaceSoft), in: .rect(cornerRadius: 12))
                    Beside {
                        ForEach([100, 500, 1000], id: \.self) { n in
                            Button { typed = n.formatted(.number.grouping(.never)) } label: {
                                Text(n, format: .number).font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color(.ink))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(PhotoChoice.number(in: typed) == n ? AnyShapeStyle(.brand(.accent)) : AnyShapeStyle(Color(.line))) }
                            .accessibilityAddTraits(PhotoChoice.number(in: typed) == n ? .isSelected : [])
                        }
                    }
                    Text("LocalFlow takes the newest ones that were not sent yet. The next time it goes on with the ones after them.").font(.footnote).foregroundStyle(Color(.muted))
                }
                PrimaryButton("Continue") {
                    guard let number = PhotoChoice.number(in: typed) else { return }
                    done(number)
                    dismiss()
                }
                .disabled(PhotoChoice.number(in: typed) == nil)
            }
            .navigationTitle("A number of photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// How many photos can still be sent without paying.
struct FreeCard: View {
    let left: Int
    let showPlans: () -> Void

    var body: some View {
        Card {
            Beside {
                Avatar(systemImage: "gift", kind: left > 0 ? .good : .off)
                Text(left > 0 ? "\(left) free photos left" : "The free photos are used up").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: showPlans) { Text("Plans").font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(.rect) }
            }
        }
    }
}
