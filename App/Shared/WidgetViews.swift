import AppIntents
import CoreText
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

/// Full-bleed cover whose foot dissolves into a blur for the transport band (MediaWidgetArt.render):
/// the blurred copy ramps in over a region far taller than the band and stops short of full, then a
/// scrim darkens the band itself.
struct WidgetCoverBackdrop: View {
    var art: WidgetArt?
    /// Height of the transport band in points.
    var band: CGFloat

    /// MediaWidgetArt.BLUR_REGION_SCALE: how much taller than the band the blur's ramp is.
    static let blurRegionScale: CGFloat = 2.2

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let effectiveBand = min(max(band, 0), height)
            let region = min(effectiveBand * Self.blurRegionScale, height)
            let rampStart = (height - region) / height
            let bandStart = (height - effectiveBand) / height
            ZStack {
                if let art {
                    Image(uiImage: art.cover)
                        .resizable()
                        .widgetArtwork()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    Image(uiImage: art.softened)
                        .resizable()
                        .widgetArtwork()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .clear, location: rampStart),
                                    .init(color: .black.opacity(0.35), location: rampStart + (bandStart - rampStart) * 0.6),
                                    .init(color: .black.opacity(0.92), location: bandStart),
                                    .init(color: .black.opacity(0.92), location: 1),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: max(0, bandStart - 0.12)),
                            .init(color: .black.opacity(0.45), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    WidgetPlaceholderArt()
                }
            }
        }
        .accessibilityHidden(true)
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
            LinearGradient(
                colors: [top, bottom],
                startPoint: .top,
                endPoint: .bottom
            )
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

private struct WidgetAccentedLogoModifier: ViewModifier {
    var isAccented: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isAccented {
            content.widgetAccentable()
        } else {
            content
        }
    }
}

/// Standalone white BitChord wave glyph used across all widget appearances (Light, Dark,
/// Tinted, and Clear), matching Spotify's borderless top-right brand mark.
struct WidgetBrandLogo: View {
    var size: CGFloat = 21
    var forcedRenderingMode: WidgetRenderingMode? = nil
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isAccented = (forcedRenderingMode ?? renderingMode) == .accented
        BitChordWaveGlyph()
            .fill(.white)
            .frame(width: size, height: size)
            .offset(y: -size * 0.14)
            .modifier(WidgetAccentedLogoModifier(isAccented: isAccented))
            .accessibilityHidden(true)
    }
}

/// High-contrast circular Play/Pause button matching Spotify's button in Normal, Clear, and Tinted modes.
struct WidgetCircularPlayButton: View {
    var symbol: String
    var label: String
    var isLive: Bool
    var size: CGFloat = 42
    var forcedRenderingMode: WidgetRenderingMode? = nil

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isAccented = (forcedRenderingMode ?? renderingMode) == .accented
        let circle = Group {
            if isAccented {
                // Native SF Symbol vector cutout: crisp transparent play/pause glyph in Clear & Tinted
                // modes with zero blendMode/compositingGroup flash or white-on-white override.
                Image(systemName: symbol == "play.fill" ? "play.circle.fill" : "pause.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundStyle(.white.opacity(isLive ? 0.92 : 0.45))
                    .contentTransition(.identity)
            } else {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(isLive ? 1.0 : 0.45))
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.40, weight: .bold))
                        .foregroundStyle(Color.black)
                        .offset(x: symbol == "play.fill" ? 1.5 : 0)
                        .contentTransition(.identity)
                }
                .frame(width: size, height: size)
            }
        }
        .transaction { $0.animation = nil }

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
                        .widgetArtwork()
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

/// Full-width bottom-edge playback progress bar rendering the exact same track geometry, thickness,
/// opacity, and bottom alignment in both playing and paused states across all appearances.
struct WidgetProgressBar: View {
    var snapshot: NowPlayingSnapshot?
    var height: CGFloat = 3
    var entryDate: Date = .now
    var forcedRenderingMode: WidgetRenderingMode? = nil
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let isAccented = (forcedRenderingMode ?? renderingMode) == .accented
        let fraction = Self.progressFraction(for: snapshot, at: entryDate)

        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.white.opacity(isAccented ? 0.24 : 0.22))
                Rectangle()
                    .fill(.white.opacity(0.92))
                    .frame(width: max(0, proxy.size.width * fraction))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .modifier(WidgetAccentedLogoModifier(isAccented: isAccented))
    }

    static func progressFraction(for snapshot: NowPlayingSnapshot?, at date: Date) -> Double {
        guard let snapshot, snapshot.durationMs > 0 else { return 0 }
        let durationSec = Double(snapshot.durationMs) / 1_000.0
        let basePositionSec = Double(max(snapshot.positionMs, 0)) / 1_000.0
        let elapsedSec = snapshot.isPlaying
            ? basePositionSec + max(0, date.timeIntervalSince(snapshot.updatedAt))
            : basePositionSec
        return min(1, max(0, elapsedSec / durationSec))
    }
}

/// One transport glyph used by the pill widget.
extension Image {
    /// Follows the user's tint on a Tinted Home Screen as a desaturated cover (iOS 18's
    /// `widgetAccentedRenderingMode`); iOS 17 tints it, as the system always did.
    @ViewBuilder
    func widgetArtwork() -> some View {
        if #available(iOS 18.0, *) {
            widgetAccentedRenderingMode(.accentedDesaturated)
        } else {
            self
        }
    }
}

/// A track's progress bar: it runs on its own while playing (`ProgressView(timerInterval:)`, so the
/// widget isn't reloaded every second) and stands still when paused.
struct WidgetLiveProgressBar: View {
    var progress: WidgetProgress

    var body: some View {
        switch progress {
        case .playing(let interval):
            ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
        case .paused(let fraction):
            ProgressView(value: fraction)
        }
    }
}

/// One transport glyph: a live App Intent button with a track, a plain dimmed glyph without one (so
/// the tap falls through to the widget's URL and opens the app, like MediaWidget's `open` intent).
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

/// Spotify Mix-inspired widget typography backed by bundled Figtree static weights (OFL-1.1),
/// preserving CoreText's native multilingual fallback cascade for Tamil, Malayalam, Hindi, etc.
enum WidgetTypography {
    static let regularFontName = "Figtree-Regular"
    static let semiBoldFontName = "Figtree-SemiBold"
    static let boldFontName = "Figtree-Bold"
    static let fontFileNames = ["Figtree-Regular.ttf", "Figtree-SemiBold.ttf", "Figtree-Bold.ttf"]

    static let smallTitleSize: CGFloat = 13.5
    static let smallArtistSize: CGFloat = 11
    static let mediumTitleSize: CGFloat = 14
    static let mediumArtistSize: CGFloat = 11.5
    static let pillTitleSize: CGFloat = 15

    static let titleTracking: CGFloat = -0.30
    static let artistTracking: CGFloat = -0.10
    static let pillTitleTracking: CGFloat = -0.20
    static let titleLineSpacing: CGFloat = -0.5
    static let titleArtistSpacing: CGFloat = 2.5

    private static let registrationOnce: Void = {
        for filename in fontFileNames {
            let name = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            guard let url = Bundle.main.url(forResource: name, withExtension: ext)
                ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Fonts")
            else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    /// Registers bundled widget fonts on demand if rendered outside a `UIAppFonts` host process.
    static func ensureRegistered() {
        _ = registrationOnce
    }

    static func titleFont(size: CGFloat) -> Font {
        ensureRegistered()
        if UIFont(name: boldFontName, size: size) != nil {
            return .custom(boldFontName, size: size, relativeTo: .subheadline)
        }
        return .system(size: size, weight: .bold)
    }

    static func artistFont(size: CGFloat) -> Font {
        ensureRegistered()
        if UIFont(name: regularFontName, size: size) != nil {
            return .custom(regularFontName, size: size, relativeTo: .caption)
        }
        return .system(size: size, weight: .regular)
    }

    static func pillTitleFont(size: CGFloat) -> Font {
        ensureRegistered()
        if UIFont(name: semiBoldFontName, size: size) != nil {
            return .custom(semiBoldFontName, size: size, relativeTo: .callout)
        }
        return .system(size: size, weight: .semibold)
    }
}

/// Layout metrics shared across Spotify-style Small and Medium widgets and regression tests.
enum WidgetLayoutMetrics {
    static let contentPadding: CGFloat = 14
    static let compactContentPadding: CGFloat = 12
    static let progressBarHeight: CGFloat = 3
    static let smallPlayButtonSize: CGFloat = 42
    static let compactPlayButtonSize: CGFloat = 36
    static let mediumPlayButtonSize: CGFloat = 40
    static let brandLogoSize: CGFloat = 21

    static func smallArtworkSize(forSide side: CGFloat) -> CGFloat {
        min(76, max(54, (side * 0.42).rounded()))
    }
}

/// Spotify-style Small Widget (2×2): album artwork upper-left, standalone BitChord wave glyph
/// upper-right, 2-line bold title + 1-line artist lower-left, larger circular Play/Pause
/// lower-right, and full-width bottom-edge playback progress bar.
struct CompactWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var entryDate: Date = .now
    var canvas: WidgetCanvas = .widgetKit
    var forcedRenderingMode: WidgetRenderingMode? = nil

    var body: some View {
        let face = WidgetFace(snapshot)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let pad: CGFloat = side < 145 ? WidgetLayoutMetrics.compactContentPadding : WidgetLayoutMetrics.contentPadding
            let artSize = WidgetLayoutMetrics.smallArtworkSize(forSide: side)
            let buttonSize: CGFloat = side < 145 ? WidgetLayoutMetrics.compactPlayButtonSize : WidgetLayoutMetrics.smallPlayButtonSize
            let logoSize: CGFloat = side < 145 ? 19 : WidgetLayoutMetrics.brandLogoSize

            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        WidgetArtTile(image: art?.cover, cornerRadius: 8, forcedRenderingMode: forcedRenderingMode)
                            .frame(width: artSize, height: artSize)
                            .accessibilityLabel(SharedStrings.widgetArtwork)
                        Spacer(minLength: 6)
                        WidgetBrandLogo(size: logoSize, forcedRenderingMode: forcedRenderingMode)
                    }

                    Spacer(minLength: 4)

                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: WidgetTypography.titleArtistSpacing) {
                            Text(face.title)
                                .font(WidgetTypography.titleFont(size: WidgetTypography.smallTitleSize))
                                .tracking(WidgetTypography.titleTracking)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .lineSpacing(WidgetTypography.titleLineSpacing)
                                .truncationMode(.tail)
                                .fixedSize(horizontal: false, vertical: true)
                            if face.hasTrack, let artist = face.artist {
                                Text(artist)
                                    .font(WidgetTypography.artistFont(size: WidgetTypography.smallArtistSize))
                                    .tracking(WidgetTypography.artistTracking)
                                    .foregroundStyle(.white.opacity(0.78))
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
                }
                .padding(.horizontal, pad)
                .padding(.top, pad)
                .padding(.bottom, pad)
                .frame(width: geo.size.width, height: geo.size.height)

                if face.hasTrack, (snapshot?.durationMs ?? 0) > 0 {
                    WidgetProgressBar(snapshot: snapshot, height: WidgetLayoutMetrics.progressBarHeight, entryDate: entryDate, forcedRenderingMode: forcedRenderingMode)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors, forcedRenderingMode: forcedRenderingMode)
        }
        .widgetURL(SharedConstants.openAppURL)
    }
}

/// Spotify-style Medium Widget (4×2): upper artwork + 2-line title / 1-line artist + circular
/// Play/Pause + standalone BitChord logo, subtle divider, 4 recently played artwork tiles, and
/// full-width bottom-edge playback progress bar.
struct WideWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var recentArt: [String: UIImage] = [:]
    var entryDate: Date = .now
    var canvas: WidgetCanvas = .widgetKit
    var forcedRenderingMode: WidgetRenderingMode? = nil

    var body: some View {
        let face = WidgetFace(snapshot)
        let recents = Array((snapshot?.recentItems ?? []).prefix(4))

        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    WidgetArtTile(image: art?.cover, cornerRadius: 8, forcedRenderingMode: forcedRenderingMode)
                        .frame(width: 54, height: 54)
                        .accessibilityLabel(SharedStrings.widgetArtwork)

                    VStack(alignment: .leading, spacing: WidgetTypography.titleArtistSpacing) {
                        Text(face.title)
                            .font(WidgetTypography.titleFont(size: WidgetTypography.mediumTitleSize))
                            .tracking(WidgetTypography.titleTracking)
                            .foregroundStyle(.white)
                            .lineLimit(face.hasTrack ? 2 : 1)
                            .lineSpacing(WidgetTypography.titleLineSpacing)
                            .truncationMode(.tail)
                        if face.hasTrack, let artist = face.artist {
                            Text(artist)
                                .font(WidgetTypography.artistFont(size: WidgetTypography.mediumArtistSize))
                                .tracking(WidgetTypography.artistTracking)
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    WidgetCircularPlayButton(
                        symbol: face.toggleSymbol,
                        label: face.toggleLabel,
                        isLive: face.hasTrack,
                        size: WidgetLayoutMetrics.mediumPlayButtonSize,
                        forcedRenderingMode: forcedRenderingMode
                    )

                    WidgetBrandLogo(size: WidgetLayoutMetrics.brandLogoSize, forcedRenderingMode: forcedRenderingMode)
                        .frame(height: 54, alignment: .top)
                }

                Rectangle()
                    .fill(.white.opacity(0.12))
                    .frame(height: 0.5)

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
                .frame(maxHeight: 50)
            }
            .padding(.horizontal, WidgetLayoutMetrics.contentPadding)
            .padding(.top, 13)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if face.hasTrack, (snapshot?.durationMs ?? 0) > 0 {
                WidgetProgressBar(snapshot: snapshot, height: WidgetLayoutMetrics.progressBarHeight, entryDate: entryDate, forcedRenderingMode: forcedRenderingMode)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) {
            WidgetAdaptiveBackground(colors: snapshot?.backgroundColors, forcedRenderingMode: forcedRenderingMode)
        }
        .widgetURL(SharedConstants.openAppURL)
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
                    .font(WidgetTypography.pillTitleFont(size: WidgetTypography.pillTitleSize))
                    .tracking(WidgetTypography.pillTitleTracking)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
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
        .widgetURL(SharedConstants.openAppURL)
    }
}

/// The 4×4 (systemLarge): the 2×2's cover and soft foot, with the title, the progress and all five
/// controls (Like, previous, play/pause, next, Shuffle) on it.
struct LargeWidgetView: View {
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var canvas: WidgetCanvas = .widgetKit

    static let band: CGFloat = 132

    var body: some View {
        let face = WidgetFace(snapshot)
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(face.title)
                    .font(.system(.title3, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if face.hasTrack, let artist = face.artist {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            WidgetLiveProgressBar(progress: snapshot?.progress ?? .paused(0))
                .tint(.white)
                .opacity(face.hasTrack ? 1 : WidgetFace.disabledOpacity)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                WidgetControl(intent: ToggleLikeIntent(), symbol: face.likeSymbol, label: face.likeLabel,
                              opacity: face.opacity(.like), isLive: face.hasTrack, glyph: 18, height: 44)
                WidgetControl(intent: PreviousTrackIntent(), symbol: "backward.fill", label: SharedStrings.widgetPrevious,
                              opacity: face.opacity(.previous), isLive: face.hasTrack, glyph: 20, height: 44)
                WidgetControl(intent: TogglePlaybackIntent(), symbol: face.toggleSymbol, label: face.toggleLabel,
                              opacity: face.opacity(.togglePlayPause), isLive: face.hasTrack, glyph: 26, height: 44)
                WidgetControl(intent: NextTrackIntent(), symbol: "forward.fill", label: SharedStrings.widgetNext,
                              opacity: face.opacity(.next), isLive: face.hasTrack, glyph: 20, height: 44)
                WidgetControl(intent: ToggleShuffleIntent(), symbol: "shuffle", label: face.shuffleLabel,
                              opacity: face.opacity(.shuffle), isLive: face.hasTrack, glyph: 18, height: 44,
                              isOn: face.hasTrack && face.shuffleEnabled)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .widgetAccentable()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetBackground(canvas) { WidgetCoverBackdrop(art: art, band: Self.band) }
        .widgetURL(SharedConstants.openAppURL)
    }
}
