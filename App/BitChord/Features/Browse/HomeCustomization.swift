import BitChordCore
import SwiftUI

/// Per-device display preferences. The raw feed remains intact, including its continuation.
struct HomeShelfLayout: Codable, Equatable {
    var order: [String] = []
    var hidden: Set<String> = []

    static func decode(_ data: Data) -> Self {
        (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    var encoded: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    func ordered(_ shelves: [HomeShelf], speedDial: Bool) -> [HomeShelf] {
        var remaining = shelves
        var result: [HomeShelf] = []
        for key in order {
            if let index = remaining.firstIndex(where: { $0.feedKey == key }) {
                result.append(remaining.remove(at: index))
            }
        }
        if speedDial, order.isEmpty,
           let index = remaining.firstIndex(where: { Self.isSpeedDial($0) }) {
            result.append(remaining.remove(at: index))
        }
        return result + remaining
    }

    func visible(_ shelves: [HomeShelf], speedDial: Bool,
                 hideRecents: Bool, hideTopPicks: Bool, hideMoods: Bool) -> [HomeShelf] {
        ordered(shelves, speedDial: speedDial).filter { shelf in
            !hidden.contains(shelf.feedKey)
                && !(hideRecents && Self.isRecents(shelf))
                && !(hideTopPicks && Self.isTopPicks(shelf))
                && !(hideMoods && Self.isMood(shelf))
        }
    }

    static func isSpeedDial(_ shelf: HomeShelf) -> Bool {
        ["listen again", "speed dial", "nghe lại", "もう一度聴く", L10n.shelfListenAgain.lowercased(), L10n.speedDial.lowercased()].contains(shelf.feedKey)
    }

    static func isRecents(_ shelf: HomeShelf) -> Bool {
        ["recents", "recently played", "gần đây", "最近", L10n.shelfRecents.lowercased()].contains(shelf.feedKey)
    }

    static func isTopPicks(_ shelf: HomeShelf) -> Bool {
        ["top picks for you", "top picks"].contains(shelf.feedKey)
    }

    static func isMood(_ shelf: HomeShelf) -> Bool {
        ["find your mood", "moods & genres", "moods and genres"].contains(shelf.feedKey)
    }
}

struct HomeCustomizationSheet: View {
    let shelves: [HomeShelf]
    @Binding var layout: HomeShelfLayout
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let ordered = layout.ordered(shelves, speedDial: settings.homeSpeedDial)
                    ForEach(ordered, id: \.feedKey) { shelf in
                        Toggle(ShelfLocalization.title(shelf.title), isOn: Binding(
                            get: {
                                !layout.hidden.contains(shelf.feedKey)
                                    && !(settings.hideRecents && HomeShelfLayout.isRecents(shelf))
                                    && !(settings.hideTopPicks && HomeShelfLayout.isTopPicks(shelf))
                                    && !(settings.hideHomeMoods && HomeShelfLayout.isMood(shelf))
                            },
                            set: { shown in
                                if shown {
                                    layout.hidden.remove(shelf.feedKey)
                                    if HomeShelfLayout.isRecents(shelf) { settings.hideRecents = false }
                                    if HomeShelfLayout.isTopPicks(shelf) { settings.hideTopPicks = false }
                                    if HomeShelfLayout.isMood(shelf) { settings.hideHomeMoods = false }
                                } else { layout.hidden.insert(shelf.feedKey) }
                            }
                        ))
                    }
                    .onMove { from, to in
                        var keys = ordered.map(\.feedKey)
                        keys.move(fromOffsets: from, toOffset: to)
                        let known = Set(keys)
                        layout.order = keys + layout.order.filter { !known.contains($0) }
                    }
                } footer: {
                    Text(L10n.customizeHomeSubtitle)
                }
                Button(L10n.resetToDefault) {
                    layout = HomeShelfLayout()
                    settings.hideRecents = false
                    settings.hideTopPicks = false
                    settings.hideHomeMoods = false
                    settings.homeSpeedDial = false
                }
            }
            .navigationTitle(L10n.customizeHome)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }
                }
            }
        }
    }
}

/// Speed dial reuses YouTube's real Listen again shelf, not synthetic or random tracks.
struct HomeSpeedDialGrid: View {
    let shelf: HomeShelf
    let width: CGFloat
    let onOpen: (ShelfItem) -> Void
    let onMenu: (ShelfItem) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : (width > 700 ? 6 : 3)
        let spacing: CGFloat = 12
        let tile = max(1, (width - 2 * BrowseMetrics.gutter - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        VStack(alignment: .leading, spacing: 0) {
            BrowseSectionHeader(title: L10n.speedDial)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: spacing), count: columns),
                      alignment: .leading, spacing: spacing) {
                ForEach(Array(shelf.items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        CroppedArtwork(raw: item.thumbnailUrl, pixels: ArtworkSize.card,
                                       width: tile, cornerRadius: 12)
                        Text(item.title).font(BrowseFont.title).lineLimit(1)
                        Text(ShelfLocalization.cardSubtitle(item.subtitle))
                            .font(BrowseFont.body).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: tile, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .cardGestures(item: item, onOpen: onOpen, onMenu: onMenu)
                }
            }
            .padding(.horizontal, BrowseMetrics.gutter)
        }
        .padding(.bottom, BrowseMetrics.shelfBottom)
        .accessibilityIdentifier("home.speedDial")
    }
}
