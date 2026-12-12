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
        let entry = current()
        let policy: TimelineReloadPolicy
        if let snapshot = entry.snapshot, snapshot.isPlaying, snapshot.durationMs > snapshot.positionMs {
            let remainingSec = max(5, Double(snapshot.durationMs - snapshot.positionMs) / 1_000.0)
            policy = .after(Date().addingTimeInterval(min(remainingSec, 300)))
        } else {
            policy = .never
        }
        completion(Timeline(entries: [entry], policy: policy))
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
