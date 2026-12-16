import Foundation

/// An account-bound outbox. Never forwards listening history to a different server or account.
public actor ResonanceOutbox {
    private struct Row: Codable {
        let listen: ResonanceListen
        var attempts: Int = 0
    }
    private struct Disk: Codable {
        var owner: UUID
        var rows: [Row]
    }
    private let file: URL
    private var disk: Disk?
    private var running = false
    private var invalidated = Set<UUID>()

    public init(file: URL) {
        self.file = file
        self.disk = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Disk.self, from: $0) }
    }

    public func forget(_ owner: UUID) {
        invalidated.insert(owner)
        if disk?.owner == owner {
            disk = nil
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func enqueue(_ listen: ResonanceListen, owner: UUID) {
        guard !invalidated.contains(owner) else { return }
        if disk?.owner != owner { disk = Disk(owner: owner, rows: []) }
        guard disk?.rows.contains(where: { $0.listen.id == listen.id }) == false else { return }
        disk?.rows.append(Row(listen: listen))
        if let count = disk?.rows.count, count > 200 { disk?.rows.removeFirst(count - 200) }
        persist()
    }

    public func flush(owner: UUID, deliver: @Sendable (ResonanceListen) async -> Int) async {
        guard !running, !invalidated.contains(owner) else { return }
        running = true
        defer { running = false }
        while disk?.owner == owner, let row = disk?.rows.first, !Task.isCancelled,
              !invalidated.contains(owner) {
            let status = await deliver(row.listen)
            if status == 0 { return } // the owner has disabled or changed the configuration
            guard disk?.owner == owner, disk?.rows.first?.listen.id == row.listen.id,
                  !invalidated.contains(owner) else { return }
            if ResonanceClient.isRetryable(status), row.attempts < 7 {
                disk?.rows[0].attempts += 1
                persist()
                // Back off until the next playback event; no hot retry loop.
                return
            }
            disk?.rows.removeFirst()
            persist()
            // An invalid credential is not a reason to submit further private history.
            if status == 401 || status == 403 { return }
        }
    }

    private func persist() {
        guard let disk, let data = try? JSONEncoder().encode(disk) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
