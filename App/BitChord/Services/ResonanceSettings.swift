import BitChordCore
import Foundation
import Integrations
import Observation

/// The server URL, name and token are stored together in the Keychain, never in backups.
/// A fresh configuration receives a fresh identity so old listens cannot cross accounts.
@MainActor
@Observable
final class ResonanceSettings {
    static let shared = ResonanceSettings()
    private static let key = "resonance_account_v1"
    private struct Record: Codable {
        var account: ResonanceAccount
        var enabled: Bool
        var nowPlaying: Bool
        var primaryArtistOnly: Bool
        var threshold: Int
    }

    private let credentials: CredentialStoring
    @ObservationIgnored let outbox: ResonanceOutbox
    private var record: Record?
    var account: ResonanceAccount? { record?.account }
    var enabled: Bool { record?.enabled == true }
    var nowPlaying: Bool { record?.nowPlaying == true }
    var primaryArtistOnly: Bool { record?.primaryArtistOnly == true }
    var threshold: Int { record?.threshold ?? 50 }

    init(credentials: CredentialStoring = KeychainStore(), outbox: ResonanceOutbox? = nil) {
        self.credentials = credentials
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "BitChord/resonance_outbox.json")
            ?? FileManager.default.temporaryDirectory.appending(path: "resonance_outbox.json")
        self.outbox = outbox ?? ResonanceOutbox(file: file)
        record = (try? credentials.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    func connect(_ account: ResonanceAccount) throws {
        let previous = record?.account.id
        let next = Record(account: account, enabled: true, nowPlaying: true, primaryArtistOnly: false, threshold: 50)
        try write(next)
        if let previous, previous != account.id { Task { await outbox.forget(previous) } }
    }

    func disconnect() throws {
        let previous = record?.account.id
        try credentials.removeValue(forKey: Self.key)
        record = nil
        if let previous { Task { await outbox.forget(previous) } }
    }

    func update(enabled: Bool? = nil, nowPlaying: Bool? = nil, primaryArtistOnly: Bool? = nil, threshold: Int? = nil) throws {
        guard var next = record else { return }
        if let enabled { next.enabled = enabled }
        if let nowPlaying { next.nowPlaying = nowPlaying }
        if let primaryArtistOnly { next.primaryArtistOnly = primaryArtistOnly }
        if let threshold { next.threshold = min(100, max(10, threshold)) }
        try write(next)
    }

    private func write(_ next: Record) throws {
        try credentials.setData(JSONEncoder().encode(next), forKey: Self.key)
        record = next
    }

    func isCurrent(_ account: ResonanceAccount) -> Bool { enabled && record?.account.id == account.id }
}
