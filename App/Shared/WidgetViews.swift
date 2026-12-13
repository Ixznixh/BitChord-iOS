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

/// Smooth artwork-derived gradient background matching Spotify's rich saturated widget cards
/// while automatically yielding to system glass in Clear/Tinted Home Screen modes.
struct WidgetAdaptiveBackground: View {
    var colors: WidgetPaletteColors?
    var forcedRenderingMode: WidgetRenderingMode? = nil
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if (forcedRenderingMode ?? renderingMode) == .accented {
            Color.clear
        } else {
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
                    colors: [.clear, .black.opacity(0.14)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .accessibilityHidden(true)
        }
    }
}

/// Pure monochrome vector of BitChord's three curved sound-wave arcs (matching BitChord's
/// iOS 26 Clear dock icon) used when the widget is rendered in Clear or Tinted mode.
struct BitChordWaveGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side / 2
        let oy = rect.midY - side / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * side, y: oy + y * side)
        }
        func arc(_ sx: CGFloat, _ sy: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ ex: CGFloat, _ ey: CGFloat, _ width: CGFloat) -> Path {
            var p = Path()
            p.move(to: pt(sx, sy))
            p.addQuadCurve(to: pt(ex, ey), control: pt(cx, cy))
            return p.strokedPath(StrokeStyle(lineWidth: width * side, lineCap: .round, lineJoin: .round))
        }
        var combined = Path()
        combined.addPath(arc(0.24, 0.25, 0.52, 0.39, 0.84, 0.33, 0.088))
        combined.addPath(arc(0.16, 0.44, 0.49, 0.61, 0.87, 0.54, 0.095))
        combined.addPath(arc(0.08, 0.64, 0.46, 0.84, 0.90, 0.76, 0.105))
        return combined
    }
}

/// Original BitChord app icon badge in Normal mode, and borderless white/accented
/// wave glyph in Clear/Tinted mode (matching Spotify's top-right badge behavior).
struct WidgetBrandLogo: View {
    var size: CGFloat = 20
    var forcedRenderingMode: WidgetRenderingMode? = nil
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if (forcedRenderingMode ?? renderingMode) == .accented {
            BitChordWaveGlyph()
                .fill(.white)
                .frame(width: size, height: size)
                .widgetAccentable()
                .accessibilityHidden(true)
        } else {
            Image("BitChordAppIcon")
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
                )
                .accessibilityHidden(true)
        }
    }
}

/// High-contrast circular Play/Pause button matching Spotify's button in Normal, Clear, and Tinted modes.
struct WidgetCircularPlayButton: View {
    var symbol: String
    var label: String
    var isLive: Bool
    var size: CGFloat = 36
    var forcedRenderingMode: WidgetRenderingMode? = nil

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isAccented = (forcedRenderingMode ?? renderingMode) == .accented
        let circle = ZStack {
            Circle()
                .fill(.white.opacity(isLive ? (isAccented ? 0.92 : 1.0) : 0.40))
            if isAccented {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .bold))
                    .offset(x: symbol == "play.fill" ? 1 : 0)
                    .blendMode(.destinationOut)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.black)
                    .offset(x: symbol == "play.fill" ? 1 : 0)
            }
        }
        .compositingGroup()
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

/// Artwork tile adapting cleanly across Normal (full color), Clear (desaturated glass), and Tinted modes.
struct WidgetArtTile: View {
    var image: UIImage?
    var cornerRadius: CGFloat = 8
    var forcedRenderingMode: WidgetRenderingMode? = nil

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let activeMode = forcedRenderingMode ?? renderingMode
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let image {
                if #available(iOS 18.0, *) {
                    if activeMode == .accented {
                        Image(uiImage: image)
                            .resizable()
                            .widgetAccentedRenderingMode(.desaturated)
                            .scaledToFill()
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .widgetAccentedRenderingMode(.fullColor)
                            .scaledToFill()
                    }
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            } else if activeMode == .accented {
                ZStack {
                    Color.white.opacity(0.14)
                    Image(systemName: "music.note")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
            } else {
                WidgetPlaceholderArt()
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(.white.opacity(activeMode == .accented ? 0.16 : 0.08), lineWidth: 0.5)
        )
    }
}

/// Playback progress bar supporting live WidgetKit date interpolation while playing and
/// static fraction display while paused.
struct WidgetProgressBar: View {
    var snapshot: NowPlayingSnapshot?
    var height: CGFloat = 2.5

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
            .frame(height: height)
            .scaleEffect(x: 1, y: max(0.55, height / 4.0), anchor: .center)
        } else {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.24))
                    Capsule()
                        .fill(.white.opacity(0.90))
                        .frame(width: max(0, proxy.size.width * fraction))
                }
            }
            .frame(height: height)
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

/// Spotify-style Small Widget (2×2): responsive large artwork upper-left, BitChord badge
/// upper-right, 2-line title + artist lower-left, circular Play/Pause lower-right, subtle progress bar.
struct CompactWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var canvas: WidgetCanvas = .widgetKit
    var forcedRenderingMode: WidgetRenderingMode? = nil

    var body: some View {
        let face = WidgetFace(snapshot)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let artSize = min(84, max(58, (side * 0.46).rounded()))
            let buttonSize: CGFloat = side < 145 ? 32 : 36

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    WidgetArtTile(image: art?.cover, cornerRadius: 8, forcedRenderingMode: forcedRenderingMode)
                        .frame(width: artSize, height: artSize)
                        .accessibilityLabel(SharedStrings.widgetArtwork)
                    Spacer(minLength: 6)
                    WidgetBrandLogo(size: 20, forcedRenderingMode: forcedRenderingMode)
                }

                Spacer(minLength: 4)

                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(face.title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .lineSpacing(-1.5)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                        if face.hasTrack, let artist = face.artist {
                            Text(artist)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    WidgetCircularPlayButton(
                        symbol: face.toggleSymbol,
                        label: face.toggleLabel,
                        isLive: face.hasTrack,
                        size: buttonSize,
                        forcedRenderingMode: forcedRenderingMode
                    )
                }

                if face.hasTrack, (snapshot?.durationMs ?? 0) > 0 {
                    WidgetProgressBar(snapshot: snapshot, height: 2)
                        .padding(.top, 5)
                }
            }
            .padding(12)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors, forcedRenderingMode: forcedRenderingMode)
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}

/// Spotify-style Medium Widget (4×2): upper artwork + title/artist + circular Play/Pause +
/// BitChord badge, middle progress indicator, lower 4 recently played artwork tiles.
struct WideWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var recentArt: [String: UIImage] = [:]
    var canvas: WidgetCanvas = .widgetKit
    var forcedRenderingMode: WidgetRenderingMode? = nil

    var body: some View {
        let face = WidgetFace(snapshot)
        let recents = Array((snapshot?.recentItems ?? []).prefix(4))

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                WidgetArtTile(image: art?.cover, cornerRadius: 8, forcedRenderingMode: forcedRenderingMode)
                    .frame(width: 50, height: 50)
                    .accessibilityLabel(SharedStrings.widgetArtwork)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(face.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(face.hasTrack ? 2 : 1)
                        .lineSpacing(-1.5)
                    if face.hasTrack, let artist = face.artist {
                        Text(artist)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                WidgetCircularPlayButton(
                    symbol: face.toggleSymbol,
                    label: face.toggleLabel,
                    isLive: face.hasTrack,
                    size: 36,
                    forcedRenderingMode: forcedRenderingMode
                )

                WidgetBrandLogo(size: 20, forcedRenderingMode: forcedRenderingMode)
                    .frame(maxHeight: .infinity, alignment: .top)
            }

            VStack(spacing: 5) {
                WidgetProgressBar(snapshot: snapshot, height: 2.5)
                Rectangle()
                    .fill(.white.opacity(0.12))
                    .frame(height: 0.5)
            }

            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { index in
                    if index < recents.count {
                        let item = recents[index]
                        let url = URL(string: item.deepLinkURL) ?? SharedConstants.openPlayerURL
                        Link(destination: url) {
                            WidgetArtTile(image: recentArt[item.id], cornerRadius: 8, forcedRenderingMode: forcedRenderingMode)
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
        .padding(12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors, forcedRenderingMode: forcedRenderingMode)
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}

/// The 4×1 row: the cover in a circle, the track over Like, previous, play, next and Shuffle.
struct PillWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var canvas: WidgetCanvas = .widgetKit
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let face = WidgetFace(snapshot)
        HStack(spacing: 6) {
            WidgetArtTile(image: art?.cover, cornerRadius: 32)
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
            if renderingMode == .accented {
                Color.clear
            } else {
                ZStack {
                    if let art {
                        if #available(iOS 18.0, *) {
                            Image(uiImage: art.body)
                                .resizable()
                                .widgetAccentedRenderingMode(.fullColor)
                                .scaledToFill()
                        } else {
                            Image(uiImage: art.body)
                                .resizable()
                                .scaledToFill()
                        }
                    } else {
                        WidgetAdaptiveBackground(colors: snapshot?.backgroundColors)
                    }
                    Color.black.opacity(0.12)
                }
                .accessibilityHidden(true)
            }
        }
        .widgetURL(SharedConstants.openPlayerURL)
    }
}
