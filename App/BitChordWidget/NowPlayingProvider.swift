import UIKit
import WidgetKit

/// One drawing of the widget: the last snapshot the app wrote, with its cover baked.
struct NowPlayingEntry: TimelineEntry {
    var date: Date
    /// Nil when nothing has played yet.
    var snapshot: NowPlayingSnapshot?
    var art: WidgetArt?
    var recentArt: [String: UIImage] = [:]
}

/// Reads what the app published to the App Group (NowPlayingSnapshot.load).
struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, snapshot: WidgetFace.previewSnapshot, art: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        // The gallery shows the stand-in track until something has actually played.
        if context.isPreview, NowPlayingSnapshot.load() == nil {
            completion(placeholder(in: context))
            return
        }
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let base = current()
        let now = base.date
        var entries: [NowPlayingEntry] = [base]
        let policy: TimelineReloadPolicy
        if let snapshot = base.snapshot, snapshot.isPlaying, snapshot.durationMs > snapshot.positionMs {
            let remainingSec = Double(snapshot.durationMs - snapshot.positionMs) / 1_000.0
            let stepSec: TimeInterval = 10
            let horizonSec = min(remainingSec, 180)
            var offset = stepSec
            while offset < horizonSec {
                entries.append(NowPlayingEntry(
                    date: now.addingTimeInterval(offset),
                    snapshot: snapshot,
                    art: base.art,
                    recentArt: base.recentArt
                ))
                offset += stepSec
            }
            entries.append(NowPlayingEntry(
                date: now.addingTimeInterval(horizonSec),
                snapshot: snapshot,
                art: base.art,
                recentArt: base.recentArt
            ))
            policy = .after(now.addingTimeInterval(max(5, horizonSec)))
        } else {
            policy = .never
        }
        completion(Timeline(entries: entries, policy: policy))
    }

    private func current() -> NowPlayingEntry {
        let snapshot = NowPlayingSnapshot.load()
        return NowPlayingEntry(
            date: .now,
            snapshot: snapshot,
            art: WidgetArt.load(for: snapshot),
            recentArt: WidgetArt.loadRecent(for: snapshot)
        )
    }
}
