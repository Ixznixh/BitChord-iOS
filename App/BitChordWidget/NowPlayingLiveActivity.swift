import SwiftUI
import UIKit
import WidgetKit

#if canImport(ActivityKit)
import ActivityKit

/// BitChord's Lock Screen & Dynamic Island companion Live Activity.
///
/// Complements Apple's system media controls on the Lock Screen with glanceable progress,
/// artwork accenting, AutoMix status, waveform playback indicators, and one-tap favorites,
/// falling back cleanly to the Lock Screen companion card on notch devices such as iPhone 14.
@available(iOS 16.2, *)
struct NowPlayingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingActivityAttributes.self) { context in
            LiveActivityLockScreenBanner(state: context.state)
                .widgetURL(SharedConstants.openPlayerURL)
                .activityBackgroundTint(Color(red: context.state.accentRed * 0.28, green: context.state.accentGreen * 0.28, blue: context.state.accentBlue * 0.28, opacity: 0.78))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let accent = Color(red: context.state.accentRed, green: context.state.accentGreen, blue: context.state.accentBlue)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveActivityArtworkThumb(fileName: context.state.artworkFileName, size: 46, cornerRadius: 10)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        if context.state.isAutomixing {
                            Text(SharedStrings.liveActivityAutomix)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(accent.opacity(0.32)))
                        }
                        LiveActivityWaveformIndicator(
                            isPlaying: context.state.isPlaying,
                            accent: accent,
                            size: 16
                        )
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title.isEmpty ? SharedStrings.widgetNothingPlayed : context.state.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !context.state.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(context.state.artist)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        LiveActivityProgressStrip(state: context.state, accent: accent)
                        HStack(spacing: 14) {
                            Button(intent: ToggleLikeIntent()) {
                                Image(systemName: context.state.isLiked ? "heart.fill" : "heart")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(context.state.isLiked ? accent : .white.opacity(0.85))
                                    .frame(width: 30, height: 26)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(context.state.isLiked ? SharedStrings.removeFromLiked : SharedStrings.like)

                            Spacer()

                            Button(intent: TogglePlaybackIntent()) {
                                Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 26)
                                    .background(Capsule().fill(.white.opacity(0.16)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(context.state.isPlaying ? SharedStrings.widgetPause : SharedStrings.widgetPlay)

                            Button(intent: NextTrackIntent()) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 30, height: 26)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(SharedStrings.widgetNext)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
            } compactLeading: {
                LiveActivityArtworkThumb(fileName: context.state.artworkFileName, size: 22, cornerRadius: 6)
            } compactTrailing: {
                LiveActivityWaveformIndicator(isPlaying: context.state.isPlaying, accent: accent, size: 13)
            } minimal: {
                LiveActivityWaveformIndicator(isPlaying: context.state.isPlaying, accent: accent, size: 13)
            }
            .widgetURL(SharedConstants.openPlayerURL)
            .keylineTint(accent)
        }
    }
}

@available(iOS 16.2, *)
private struct LiveActivityLockScreenBanner: View {
    let state: NowPlayingActivityAttributes.ContentState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let accent = Color(red: state.accentRed, green: state.accentGreen, blue: state.accentBlue)
        let isAccented = renderingMode == .accented
        let primaryText: Color = isAccented || colorScheme == .dark ? .white : .white

        HStack(spacing: 12) {
            LiveActivityArtworkThumb(fileName: state.artworkFileName, size: 42, cornerRadius: 9)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(state.title.isEmpty ? SharedStrings.widgetNothingPlayed : state.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                    if state.isAutomixing {
                        Text(SharedStrings.liveActivityAutomix)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.45)))
                            .widgetAccentable()
                    } else if let badge = state.statusBadge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.86))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(.white.opacity(0.14)))
                    }
                }

                if !state.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(state.artist)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }

                LiveActivityProgressStrip(state: state, accent: isAccented ? .white : accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button(intent: ToggleLikeIntent()) {
                    Image(systemName: state.isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(state.isLiked ? (isAccented ? .white : accent) : .white.opacity(0.78))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(state.isLiked ? SharedStrings.removeFromLiked : SharedStrings.like)

                LiveActivityWaveformIndicator(
                    isPlaying: state.isPlaying,
                    accent: isAccented ? .white : accent,
                    size: 16
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(state.isPlaying ? SharedStrings.liveActivityPlaying : SharedStrings.liveActivityPaused)
    }
}

@available(iOS 16.2, *)
private struct LiveActivityProgressStrip: View {
    let state: NowPlayingActivityAttributes.ContentState
    let accent: Color

    var body: some View {
        if let range = NowPlayingActivityModel.timerRange(
            positionMs: state.positionMs,
            durationMs: state.durationMs,
            isPlaying: state.isPlaying,
            updatedAt: state.updatedAt
        ) {
            ProgressView(timerInterval: range, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(accent)
            .scaleEffect(y: 0.7, anchor: .center)
            .frame(height: 4)
            .widgetAccentable()
        } else {
            let fraction = NowPlayingActivityModel.progressFraction(
                positionMs: state.positionMs,
                durationMs: state.durationMs,
                isPlaying: false,
                updatedAt: state.updatedAt
            )
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule()
                        .fill(accent)
                        .frame(width: max(0, proxy.size.width * fraction))
                }
            }
            .frame(height: 3)
            .widgetAccentable()
        }
    }
}

private struct LiveActivityArtworkThumb: View {
    let fileName: String?
    let size: CGFloat
    let cornerRadius: CGFloat
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let image = NowPlayingActivityModel.thumbnail(for: fileName, maxPixelSize: size * 3) {
                if #available(iOS 18.0, *), renderingMode == .accented {
                    Image(uiImage: image)
                        .resizable()
                        .widgetAccentedRenderingMode(.desaturated)
                        .scaledToFill()
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            } else {
                ZStack {
                    Color.white.opacity(0.14)
                    BitChordWaveGlyph()
                        .fill(.white)
                        .frame(width: size * 0.56, height: size * 0.56)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    }
}

private struct LiveActivityWaveformIndicator: View {
    let isPlaying: Bool
    let accent: Color
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let activeAnimation = isPlaying && !reduceMotion
        Image(systemName: "waveform")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(isPlaying ? accent : .white.opacity(0.5))
            .symbolEffect(.variableColor.iterative, isActive: activeAnimation)
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}
#endif
