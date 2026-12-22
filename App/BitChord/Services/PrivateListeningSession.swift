import Foundation
import Observation

/// Automatic expiration options for a session-based Private Listening session.
public enum PrivateSessionExpiry: String, CaseIterable, Codable, Identifiable, Sendable {
    case endOfSession = "Until app closes"
    case thirtyMinutes = "30 minutes"
    case oneHour = "1 hour"
    case twoHours = "2 hours"

    public var id: String { rawValue }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .endOfSession: return nil
        case .thirtyMinutes: return 30 * 60
        case .oneHour: return 60 * 60
        case .twoHours: return 2 * 60 * 60
        }
    }
}

/// Session-scoped Private Listening state.
///
/// When active:
/// - New playback is excluded from Replay statistics, Music DNA and Smart DJ learning.
/// - Normal playback controls, queue editing, explicit likes and playlist additions keep working.
/// - Private track identifiers are never persisted by this session tracker.
@MainActor
@Observable
final class PrivateListeningSession {
    static let shared = PrivateListeningSession()

    private(set) var isEnabled = false
    var expiry: PrivateSessionExpiry = .endOfSession
    private(set) var expiresAt: Date?

    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    var isCurrentlyActive: Bool {
        guard isEnabled else { return false }
        if let expiresAt, now() >= expiresAt {
            disable()
            return false
        }
        return true
    }

    var remainingTimeFormatted: String? {
        guard isCurrentlyActive, let expiresAt else { return nil }
        let remaining = max(0, Int(expiresAt.timeIntervalSince(now())))
        let minutes = remaining / 60
        let seconds = remaining % 60
        return minutes > 0 ? "\(minutes)m \(seconds)s" : "\(seconds)s"
    }

    func enable(expiry: PrivateSessionExpiry? = nil) {
        if let expiry { self.expiry = expiry }
        isEnabled = true
        if let duration = self.expiry.durationSeconds {
            expiresAt = now().addingTimeInterval(duration)
        } else {
            expiresAt = nil
        }
    }

    func disable() {
        isEnabled = false
        expiresAt = nil
    }

    func toggle() {
        if isCurrentlyActive { disable() } else { enable() }
    }
}
