import BitChordCore
import PlaybackQueue
import SwiftUI

/// Personalized, privacy-first Listen Now card that launches on-device Smart DJ mixes
/// across mood and time-of-day presets.
struct SmartDJShelf: View {
    let homeSongs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dj = model.smartDJ
        let personalized = settings.smartDjPersonalizationEnabled
        let mixTitle = dj.mixTitle(for: dj.selectedMood)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                        Text(L10n.smartDjTitle)
                            .font(BrowseFont.headline)
                            .foregroundStyle(.primary)
                    }
                    Text(personalized ? L10n.smartDjSubtitlePersonalized : L10n.smartDjSubtitleGeneric)
                        .font(BrowseFont.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Menu {
                    Button {
                        Haptics.shared.play(.select)
                        settings.smartDjPersonalizationEnabled.toggle()
                    } label: {
                        Label(
                            L10n.smartDjPersonalizationToggle,
                            systemImage: personalized ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    Divider()
                    Button(role: .destructive) {
                        dj.resetPersonalization()
                    } label: {
                        Label(L10n.smartDjResetMemory, systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: personalized ? "hand.raised.circle" : "hand.raised.slash.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.smartDjPersonalizationToggle)
                .accessibilityIdentifier("home.smartDjPrivacy")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SmartDJMood.allCases) { mood in
                        let selected = dj.selectedMood == mood
                        Button {
                            Haptics.shared.play(.select)
                            dj.selectedMood = mood
                        } label: {
                            Text(moodLabel(mood))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(selected ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(.tertiarySystemFill)),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .accessibilityIdentifier("home.smartDjMood.\(mood.rawValue)")
                    }
                }
            }
            .scrollClipDisabled()

            HStack(spacing: 10) {
                Button {
                    Task { await dj.startSession(homeSongs: homeSongs) }
                } label: {
                    HStack(spacing: 8) {
                        if dj.isBuilding {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: AppSymbol.play)
                                .font(.subheadline.weight(.bold))
                        }
                        Text(dj.isBuilding ? L10n.smartDjBuildingMix : "\(L10n.smartDjPlayMix) · \(mixTitle)")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(dj.isBuilding)
                .accessibilityIdentifier("home.smartDjPlay")
            }
        }
        .padding(14)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .padding(.horizontal, BrowseMetrics.gutter)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.smartDjCard")
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if !reduceTransparency {
            shape.fill(.ultraThinMaterial)
        } else {
            shape.fill(Color(.secondarySystemBackground))
        }
    }

    private func moodLabel(_ mood: SmartDJMood) -> String {
        switch mood {
        case .autoForNow: return L10n.smartDjMoodAuto
        case .focus: return L10n.smartDjMoodFocus
        case .workout: return L10n.smartDjMoodWorkout
        case .chill: return L10n.smartDjMoodChill
        case .discover: return L10n.smartDjMoodDiscover
        }
    }
}
