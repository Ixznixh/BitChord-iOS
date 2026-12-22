import Replay
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Native SwiftUI Music DNA screen backed strictly by real `ReplayListeningStats` data.
struct MusicDNAScreen: View {
    @Environment(AppModel.self) private var app
    @State private var period: ReplayPeriod = .allTime
    @State private var profile: MusicDNAProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Period", selection: $period) {
                    Text("Week").tag(ReplayPeriod.thisWeek)
                    Text("Month").tag(ReplayPeriod.thisMonth)
                    Text("Year").tag(ReplayPeriod.thisYear)
                    Text("All Time").tag(ReplayPeriod.allTime)
                }
                .pickerStyle(.segmented)

                if let profile {
                    if profile.isEmpty {
                        emptyState(profile)
                    } else {
                        personalityCard(profile)
                        scoreRow(profile)
                        if !profile.topGenres.isEmpty {
                            breakdownSection(title: "Top Genres", slices: profile.topGenres, tint: .pink)
                        }
                        if !profile.topLanguages.isEmpty {
                            breakdownSection(title: "Languages (Inferred)", slices: profile.topLanguages, tint: .teal)
                        }
                        if !profile.moodDistribution.isEmpty {
                            breakdownSection(title: "Mood Distribution", slices: profile.moodDistribution, tint: .indigo)
                        }
                        if !profile.topArtists.isEmpty {
                            breakdownSection(title: "Favourite Artists", slices: profile.topArtists, tint: .orange)
                        }
                        if !profile.insights.isEmpty {
                            insightsCard(profile.insights)
                        }
                    }
                } else {
                    ProgressView("Calculating your Music DNA…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
            .padding()
        }
        .navigationTitle("Music DNA")
        .task(id: period) {
            await loadDNA()
        }
    }

    private func loadDNA() async {
        let stats = app.replayStats
        let selected = period
        let computed = await Task.detached(priority: .userInitiated) {
            let summary = stats.summary(for: selected)
            return MusicDNACalculator.calculate(from: summary)
        }.value
        profile = computed
    }

    private func emptyState(_ profile: MusicDNAProfile) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(profile.personalityTitle)
                .font(.title3.weight(.semibold))
            Text(profile.personalitySubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func personalityCard(_ profile: MusicDNAProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("YOUR MUSIC PERSONALITY")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.75))
            Text(profile.personalityTitle)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text(profile.personalitySubtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.88))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.42, blue: 0.78), Color(red: 0.48, green: 0.18, blue: 0.66)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    private func scoreRow(_ profile: MusicDNAProfile) -> some View {
        HStack(spacing: 12) {
            metricTile(title: "Discovery", value: "\(Int((profile.discoveryScore * 100).rounded()))%", fraction: profile.discoveryScore, tint: .mint)
            metricTile(title: "Repeat", value: "\(Int((profile.repeatScore * 100).rounded()))%", fraction: profile.repeatScore, tint: .purple)
            metricTile(title: "Energy", value: "\(Int((profile.energyPreference * 100).rounded()))%", fraction: profile.energyPreference, tint: .orange)
        }
    }

    private func metricTile(title: String, value: String, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.bold))
            ProgressView(value: fraction)
                .tint(tint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func breakdownSection(title: String, slices: [MusicDNAProfile.Slice], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            #if canImport(Charts)
            Chart(slices) { slice in
                BarMark(
                    x: .value("Share", slice.fraction * 100),
                    y: .value("Label", slice.label)
                )
                .foregroundStyle(tint.gradient)
                .cornerRadius(6)
            }
            .frame(height: CGFloat(max(120, slices.count * 34)))
            #else
            ForEach(slices) { slice in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(slice.label).font(.subheadline)
                        Spacer()
                        Text("\(Int((slice.fraction * 100).rounded()))%").font(.caption).foregroundStyle(.secondary)
                    }
                    ProgressView(value: slice.fraction).tint(tint)
                }
            }
            #endif
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func insightsCard(_ insights: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Personalised Insights")
                .font(.headline)
            ForEach(insights, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(.mint).font(.caption)
                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
