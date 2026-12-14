import BitChordCore
import Replay
import SwiftUI

/// Replay 2.0 analytics: streak counters, daily listening activity chart, 24-hour rhythm curve,
/// and most-replayed track spotlight rendered natively over Replay's tinted mesh surface.
struct ReplayAnalyticsSection: View {
    let summary: ReplaySummary
    let ink: Color
    let onPlayTrack: (Song) -> Void

    @State private var selectedDay: ReplayDayTotal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            insightsGrid
            if let mostReplayed = summary.mostReplayed {
                mostReplayedCard(mostReplayed)
            }
            if !recentDaily.isEmpty {
                dailyActivityChart
            }
            if summary.hourOfDay.contains(where: { $0 > 0 }) {
                hourlyRhythmChart
            }
        }
        .padding(.horizontal, ReplayMetrics.gutter)
        .padding(.vertical, 10)
        .accessibilityIdentifier("replay.analytics2")
    }

    private var recentDaily: [ReplayDayTotal] {
        Array(summary.dailyTotals.suffix(14))
    }

    private var insightsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            statTile(
                symbol: "flame.fill",
                label: L10n.replayCurrentStreak,
                value: L10n.replayDaysShort(summary.currentStreakDays)
            )
            statTile(
                symbol: "trophy.fill",
                label: L10n.replayLongestStreak,
                value: L10n.replayDaysShort(summary.longestStreakDays)
            )
            statTile(
                symbol: "clock.fill",
                label: L10n.replayDailyAverage,
                value: ReplayText.listening(summary.dailyAverageMs)
            )
            statTile(
                symbol: "calendar",
                label: L10n.replayActiveDays,
                value: "\(summary.activeDaysCount)"
            )
        }
    }

    private func statTile(symbol: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink.opacity(0.65))
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink.opacity(0.65))
                    .lineLimit(1)
            }
            Text(value)
                .font(.title3.weight(.heavy).monospacedDigit())
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func mostReplayedCard(_ ranked: ReplayRankedSong) -> some View {
        Button {
            Haptics.shared.play(.tap)
            onPlayTrack(ranked.song)
        } label: {
            HStack(spacing: 12) {
                ReplayCover(
                    url: ranked.song.thumbnailUrl,
                    fallbackText: ranked.song.title,
                    size: 52,
                    shape: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.replayMostReplayed)
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(ink.opacity(0.58))
                    Text(ranked.song.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    Text("\(ranked.song.artist) · \(ReplayText.plays(ranked.plays))")
                        .font(.subheadline)
                        .foregroundStyle(ink.opacity(0.65))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: AppSymbol.play)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ink.opacity(0.75))
            }
            .padding(12)
            .background(ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("replay.mostReplayed")
    }

    private var dailyActivityChart: some View {
        let items = recentDaily
        let peakMs = max(1, items.map(\.ms).max() ?? 1)
        let activeSelection = selectedDay ?? items.max(by: { $0.ms < $1.ms })
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.replayActivityTitle)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Spacer()
                if let activeSelection {
                    Text("\(ReplayText.day(activeSelection.date)) · \(ReplayText.listening(activeSelection.ms))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.65))
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(items) { day in
                    let fraction = max(0.08, Double(day.ms) / Double(peakMs))
                    let isSelected = activeSelection?.date == day.date
                    Button {
                        Haptics.shared.play(.tick)
                        selectedDay = day
                    } label: {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(ink.opacity(isSelected ? 0.92 : 0.42))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(8, CGFloat(fraction) * 76))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: day.ms)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(ReplayText.day(day.date)), \(ReplayText.listening(day.ms))")
                }
            }
            .frame(height: 82, alignment: .bottom)
        }
        .padding(14)
        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("replay.dailyChart")
    }

    private var hourlyRhythmChart: some View {
        let peakHourMs = max(1, summary.hourOfDay.max() ?? 1)
        let peakHour = summary.peakHour
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.replayHourlyRhythm)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Spacer()
                if let peakHour {
                    Text(ReplayText.hour(peakHour))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.65))
                }
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { hour in
                    let value = hour < summary.hourOfDay.count ? summary.hourOfDay[hour] : 0
                    let fraction = value > 0 ? max(0.12, Double(value) / Double(peakHourMs)) : 0.06
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(ink.opacity(hour == peakHour ? 0.92 : (value > 0 ? 0.45 : 0.14)))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, CGFloat(fraction) * 44))
                }
            }
            .frame(height: 46, alignment: .bottom)
            .accessibilityHidden(true)

            HStack {
                Text(ReplayText.hour(0))
                Spacer()
                Text(ReplayText.hour(6))
                Spacer()
                Text(ReplayText.hour(12))
                Spacer()
                Text(ReplayText.hour(18))
            }
            .font(.caption2)
            .foregroundStyle(ink.opacity(0.5))
        }
        .padding(14)
        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("replay.hourlyChart")
    }
}
