import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Where a widget view is being drawn.
enum WidgetCanvas {
    /// On the Home Screen: the background goes to WidgetKit (`containerBackground`), which rounds
    /// and insets it itself.
    case widgetKit
    /// Inside the app (tests, debug gallery): drawn inline and rounded like a widget.
    case inline
}

/// Neutral dark stand-in cover used when a track has no cached artwork.
struct WidgetPlaceholderArt: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color(red: 0x2E / 255, green: 0x34 / 255, blue: 0x46 / 255), location: 0),
                .init(color: Color(red: 0x1B / 255, green: 0x21 / 255, blue: 0x30 / 255), location: 0.45),
                .init(color: Color(red: 0x07 / 255, green: 0x09 / 255, blue: 0x0E / 255), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Smooth artwork-derived gradient background matching Spotify's adaptive widget cards.
struct WidgetAdaptiveBackground: View {
    var colors: WidgetPaletteColors?

    var body: some View {
        let palette = colors ?? .fallback
        let top = Color(red: palette.primaryRed, green: palette.primaryGreen, blue: palette.primaryBlue)
        let bottom = Color(red: palette.secondaryRed, green: palette.secondaryGreen, blue: palette.secondaryBlue)
        ZStack {
            LinearGradient(
                colors: [top, bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            LinearGradient(
                colors: [.clear, .black.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .accessibilityHidden(true)
    }
}

/// Original BitChord app icon badge displayed in the top-right of BitChord widgets.
struct WidgetBrandLogo: View {
    var size: CGFloat = 22

    var body: some View {
        let icon = Image("BitChordAppIcon")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
            )
            .accessibilityHidden(true)

        if #available(iOS 18.0, *) {
            icon.widgetAccentedRenderingMode(.fullColor)
        } else {
            icon
        }
    }
}

/// Large circular Play/Pause button matching Spotify's widget transport button.
struct WidgetCircularPlayButton: View {
    var symbol: String
    var label: String
    var isLive: Bool
    var size: CGFloat = 38
    var accent: Color = .black

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isAccented = renderingMode == .accented
        let circle = ZStack {
            Circle()
                .fill(isAccented ? Color.white.opacity(isLive ? 0.24 : 0.12) : (isLive ? Color.white : Color.white.opacity(0.35)))
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(isAccented ? .white : accent)
                .opacity(isAccented && !isLive ? 0.45 : 1)
                .offset(x: symbol == "play.fill" ? 1 : 0)
        }
        .frame(width: size, height: size)
        .widgetAccentable()

        if isLive {
            Button(intent: TogglePlaybackIntent()) {
                circle
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        } else {
            circle.accessibilityLabel(label)
        }
    }
}

/// Artwork tile for a widget card or recently played row.
struct WidgetArtTile: View {
    var image: UIImage?
    var cornerRadius: CGFloat = 8

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let image {
                if #available(iOS 18.0, *) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .widgetAccentedRenderingMode(.fullColor)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            } else if renderingMode == .accented {
                ZStack {
                    Color.white.opacity(0.14)
                    Image(systemName: "music.note")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                WidgetPlaceholderArt()
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        )
    }
}

/// Playback progress bar supporting live WidgetKit date interpolation while playing and
/// static fraction display while paused.
struct WidgetProgressBar: View {
    var snapshot: NowPlayingSnapshot?

    var body: some View {
        let durationSec = Double(max(snapshot?.durationMs ?? 0, 0)) / 1_000.0
        let basePositionSec = Double(max(snapshot?.positionMs ?? 0, 0)) / 1_000.0
        let fraction: Double = durationSec > 0 ? min(1, max(0, basePositionSec / durationSec)) : 0

        if let snapshot, snapshot.isPlaying, durationSec > 0, basePositionSec < durationSec {
            let startDate = snapshot.updatedAt.addingTimeInterval(-basePositionSec)
            let endDate = startDate.addingTimeInterval(durationSec)
            ProgressView(timerInterval: startDate...endDate, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(.white)
            .frame(height: 3)
            .scaleEffect(x: 1, y: 0.75, anchor: .center)
        } else {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.22))
                    Capsule()
                        .fill(.white.opacity(0.88))
                        .frame(width: max(0, proxy.size.width * fraction))
                }
            }
            .frame(height: 3)
        }
    }
}

/// One transport glyph used by the pill widget.
struct WidgetControl<Intent: AppIntent>: View {
    var intent: Intent
    var symbol: String
    var label: String
    var opacity: Double
    var isLive: Bool
    var glyph: CGFloat
    var height: CGFloat
    var fillsWidth = true
    var isOn = false

    var body: some View {
        let icon = Image(systemName: symbol)
            .font(.system(size: glyph, weight: .semibold))
            .foregroundStyle(.white)
            .opacity(opacity)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(width: fillsWidth ? nil : height, height: height)
            .background {
                if isOn { Circle().fill(.white.opacity(0.2)).frame(width: height, height: height) }
            }
            .contentShape(Rectangle())
        if isLive {
            Button(intent: intent) { icon }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
        } else {
            icon.accessibilityLabel(label)
        }
    }
}

private extension View {
    @ViewBuilder
    func widgetBackground<Background: View>(_ canvas: WidgetCanvas, @ViewBuilder _ background: () -> Background) -> some View {
        switch canvas {
        case .widgetKit:
            containerBackground(for: .widget) { background() }
        case .inline:
            self.background { background() }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

/// Spotify-style Small Widget (2×2): artwork upper-left, original BitChord icon upper-right,
/// title & artist lower-left, large circular Play/Pause lower-right over dynamic artwork colors.
struct CompactWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var canvas: WidgetCanvas = .widgetKit

    var body: some View {
        let face = WidgetFace(snapshot)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WidgetArtTile(image: art?.cover, cornerRadius: 8)
                    .frame(width: 58, height: 58)
                    .accessibilityLabel(SharedStrings.widgetArtwork)
                Spacer(minLength: 8)
                WidgetBrandLogo(size: 22)
            }

            Spacer(minLength: 8)

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(face.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(face.hasTrack ? 1 : 2)
                        .truncationMode(.tail)
                    if face.hasTrack, let artist = face.artist {
                        Text(artist)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                WidgetCircularPlayButton(
                    symbol: face.toggleSymbol,
                    label: face.toggleLabel,
                    isLive: face.hasTrack,
                    size: 38
                )
            }
        }
        .padding(14)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors)
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}

/// Spotify-style Medium Widget (4×2): upper artwork + title/artist + circular Play/Pause +
/// original BitChord icon, middle progress indicator, lower 4 recently played artwork tiles.
struct WideWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var recentArt: [String: UIImage] = [:]
    var canvas: WidgetCanvas = .widgetKit

    var body: some View {
        let face = WidgetFace(snapshot)
        let recents = Array((snapshot?.recentItems ?? []).prefix(4))

        VStack(alignment: .leading, spacing: 8) {
            // Upper section: artwork, title/artist, play/pause, BitChord app icon
            HStack(spacing: 10) {
                WidgetArtTile(image: art?.cover, cornerRadius: 8)
                    .frame(width: 48, height: 48)
                    .accessibilityLabel(SharedStrings.widgetArtwork)

                VStack(alignment: .leading, spacing: 2) {
                    Text(face.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if face.hasTrack, let artist = face.artist {
                        Text(artist)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                WidgetCircularPlayButton(
                    symbol: face.toggleSymbol,
                    label: face.toggleLabel,
                    isLive: face.hasTrack,
                    size: 36
                )

                WidgetBrandLogo(size: 22)
                    .frame(maxHeight: .infinity, alignment: .top)
            }

            // Middle section: playback progress indicator + subtle separator
            VStack(spacing: 6) {
                WidgetProgressBar(snapshot: snapshot)
                Rectangle()
                    .fill(.white.opacity(0.12))
                    .frame(height: 0.5)
            }

            // Lower section: 4 recently played tiles with real cached artwork & deep links
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { index in
                    if index < recents.count {
                        let item = recents[index]
                        let url = URL(string: item.deepLinkURL) ?? SharedConstants.openPlayerURL
                        Link(destination: url) {
                            WidgetArtTile(image: recentArt[item.id], cornerRadius: 8)
                                .frame(maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fit)
                        }
                        .accessibilityLabel(item.title)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white.opacity(0.08))
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxHeight: 46)
        }
        .padding(14)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors)
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}

/// The 4×1 row: the cover in a circle, the track over Like, previous, play, next and Shuffle.
struct PillWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var canvas: WidgetCanvas = .widgetKit

    var body: some View {
        let face = WidgetFace(snapshot)
        HStack(spacing: 6) {
            Group {
                if let art {
                    Image(uiImage: art.cover).resizable().scaledToFill()
                } else {
                    WidgetPlaceholderArt()
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())
            .accessibilityLabel(SharedStrings.widgetArtwork)
            VStack(alignment: .leading, spacing: 0) {
                Text(face.pillTitle)
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                HStack(spacing: 0) {
                    WidgetControl(intent: ToggleLikeIntent(), symbol: face.likeSymbol, label: face.likeLabel,
                                  opacity: face.opacity(.like), isLive: face.hasTrack, glyph: 18, height: 38, fillsWidth: false)
                    Spacer(minLength: 0)
                    WidgetControl(intent: PreviousTrackIntent(), symbol: "backward.fill", label: SharedStrings.widgetPrevious,
                                  opacity: face.opacity(.previous), isLive: face.hasTrack, glyph: 17, height: 38, fillsWidth: false)
                    Spacer(minLength: 0)
                    WidgetControl(intent: TogglePlaybackIntent(), symbol: face.toggleSymbol, label: face.toggleLabel,
                                  opacity: face.opacity(.togglePlayPause), isLive: face.hasTrack, glyph: 21, height: 38, fillsWidth: false)
                    Spacer(minLength: 0)
                    WidgetControl(intent: NextTrackIntent(), symbol: "forward.fill", label: SharedStrings.widgetNext,
                                  opacity: face.opacity(.next), isLive: face.hasTrack, glyph: 17, height: 38, fillsWidth: false)
                    Spacer(minLength: 0)
                    WidgetControl(intent: ToggleShuffleIntent(), symbol: "shuffle", label: face.shuffleLabel,
                                  opacity: face.opacity(.shuffle), isLive: face.hasTrack, glyph: 16, height: 38, fillsWidth: false,
                                  isOn: face.hasTrack && face.shuffleEnabled)
                }
                .frame(height: 38)
            }
            .padding(.top, 4)
        }
        .padding(.leading, 7)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            ZStack {
                if let art {
                    Image(uiImage: art.body).resizable().scaledToFill()
                } else {
                    WidgetAdaptiveBackground(colors: snapshot?.backgroundColors)
                }
                Color.black.opacity(0.12)
            }
            .accessibilityHidden(true)
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}
