import SwiftUI

/// Cohesive visual themes for Lyrics Share cards and exported videos.
public enum LyricsShareTheme: String, CaseIterable, Identifiable, Sendable {
    case artwork = "Artwork"
    case midnight = "Midnight"
    case ivory = "Ivory"
    case vibrant = "Vibrant"

    public var id: String { rawValue }

    public var gradientColors: [Color] {
        switch self {
        case .artwork:
            return [Color(red: 0.12, green: 0.12, blue: 0.16), Color(red: 0.05, green: 0.05, blue: 0.08)]
        case .midnight:
            return [Color(red: 0.04, green: 0.06, blue: 0.14), Color(red: 0.01, green: 0.02, blue: 0.06)]
        case .ivory:
            return [Color(red: 0.96, green: 0.94, blue: 0.90), Color(red: 0.89, green: 0.86, blue: 0.80)]
        case .vibrant:
            return [Color(red: 0.86, green: 0.22, blue: 0.34), Color(red: 0.26, green: 0.14, blue: 0.56)]
        }
    }

    public var foregroundColor: Color {
        switch self {
        case .ivory: return Color(red: 0.10, green: 0.10, blue: 0.12)
        default: return .white
        }
    }

    public var secondaryForegroundColor: Color {
        foregroundColor.opacity(0.72)
    }
}
