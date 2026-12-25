import BitChordCore
import PlaybackQueue
import Replay
import SwiftUI
import UIKit

/// Pure helpers converting stored Replay buckets into `ReplayStreakSummary` and language splits.
enum ReplayStreaksInsights {
    /// Matches the Gregorian calendar + local time zone used when storing Replay month keys.
    static var defaultCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Extracts unique active-day dates from `ReplayStoredBucket` records (`month` = `"YYYY-MM"`).
    /// Always interprets stored year/month/day as Gregorian while preserving the supplied calendar's time zone.
    static func activeDates(from buckets: [ReplayStoredBucket], calendar: Calendar = defaultCalendar) -> [Date] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        var dates: [Date] = []
        for bucket in buckets {
            let parts = bucket.month.split(separator: "-")
            guard parts.count == 2,
                  let year = Int(parts[0]),
                  let month = Int(parts[1]) else { continue }
            for (day, ms) in bucket.days where ms > 0 {
                var components = DateComponents()
                components.calendar = gregorian
                components.timeZone = gregorian.timeZone
                components.year = year
                components.month = month
                components.day = day
                components.hour = 12
                if let date = gregorian.date(from: components) {
                    dates.append(date)
                }
            }
        }
        return dates
    }

    struct LanguageSplit: Equatable, Sendable {
        let tamil: Int
        let english: Int
        let other: Int
        var total: Int { tamil + english + other }
    }

    static func languageSplit(from summary: ReplaySummary) -> LanguageSplit {
        var tamil = 0
        var english = 0
        var other = 0
        for item in summary.songs {
            let weight = max(item.plays, 1)
            switch SmartDJLanguageHint.detect(in: item.song.title + " " + item.song.artist) {
            case .tamil: tamil += weight
            case .latin: english += weight
            default: other += weight
            }
        }
        return LanguageSplit(tamil: tamil, english: english, other: other)
    }
}

/// Compact Listening Streaks, 24-hour rhythm & language breakdown card shown inside `ReplayPage`.
struct ReplayStreaksCard: View {
    let summary: ReplaySummary
    let streaks: ReplayStreakSummary
    let ink: Color

    @State private var shareImage: UIImage?

    private struct RenderKey: Equatable {
        let totalPlays: Int
        let totalMs: Int64
        let songIds: [String]
        let hourOfDay: [Int64]
        let peakHour: Int?
        let streaks: ReplayStreakSummary
    }

    private var renderKey: RenderKey {
        RenderKey(
            totalPlays: summary.totalPlays,
            totalMs: summary.totalMs,
            songIds: summary.songs.map(\.song.videoId),
            hourOfDay: summary.hourOfDay,
            peakHour: summary.peakHour,
            streaks: streaks
        )
    }

    var body: some View {
        VStack(spacing: 10) {
            cardContent(ink: ink)
                .padding(.horizontal, ReplayMetrics.gutter)
            if let shareImage {
                ShareLink(item: Image(uiImage: shareImage), preview: SharePreview("Listening Streaks", image: Image(uiImage: shareImage))) {
                    Label("Share Streaks Card", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.85))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(ink.opacity(0.1)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 10)
        .task(id: renderKey) {
            let renderer = ImageRenderer(content:
                cardContent(ink: .white)
                    .padding(20)
                    .frame(width: 360)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.08, green: 0.09, blue: 0.14), Color(red: 0.03, green: 0.04, blue: 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            shareImage = renderer.uiImage
        }
    }

    private func cardContent(ink: Color) -> some View {
        let split = ReplayStreaksInsights.languageSplit(from: summary)
        let peakHour = summary.peakHour ?? streaks.peakHour
        let maxHour = max(summary.hourOfDay.max() ?? 1, 1)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Listening Streaks", systemImage: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(ink)
                Spacer()
                if let peakHour {
                    Text("Peak \(ReplayText.hour(peakHour))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.65))
                }
            }

            HStack(spacing: 12) {
                statBox(title: "Current", value: "\(streaks.currentStreakDays)d", ink: ink)
                statBox(title: "Longest", value: "\(streaks.longestStreakDays)d", ink: ink)
                statBox(title: "Active", value: "\(streaks.activeDaysCount)d", ink: ink)
            }

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { hour in
                    let value = hour < summary.hourOfDay.count ? summary.hourOfDay[hour] : 0
                    let ratio = CGFloat(Double(value) / Double(maxHour))
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(value > 0 ? ink.opacity(0.85) : ink.opacity(0.14))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, 34 * ratio))
                }
            }
            .frame(height: 36, alignment: .bottom)
            .accessibilityHidden(true)

            if split.total > 0 {
                HStack(spacing: 12) {
                    if split.tamil > 0 {
                        Text("Tamil \(split.tamil * 100 / split.total)%")
                    }
                    if split.english > 0 {
                        Text("English/Latin \(split.english * 100 / split.total)%")
                    }
                    if split.other > 0 {
                        Text("Other \(split.other * 100 / split.total)%")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(ink.opacity(0.68))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ink.opacity(0.12), lineWidth: 0.75))
    }

    private func statBox(title: String, value: String, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(ink)
            Text(title)
                .font(.caption)
                .foregroundStyle(ink.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
