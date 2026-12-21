import Foundation
import PlaybackQueue

/// Zero-cost portable backup payload (Files / iCloud Drive document export) for user EQ presets
/// and Smart DJ preferences. Requires no paid entitlements or Google Drive OAuth.
struct PortableBackupDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var customEQPresets: [CustomEqualizerPreset]
    var smartDJVoiceMode: SmartDJVoiceMode
    var smartDJDefaultVibe: SmartDJVibe

    init(
        schemaVersion: Int = currentSchemaVersion,
        exportedAt: Date = Date(),
        customEQPresets: [CustomEqualizerPreset],
        smartDJVoiceMode: SmartDJVoiceMode,
        smartDJDefaultVibe: SmartDJVibe
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.customEQPresets = customEQPresets
        self.smartDJVoiceMode = smartDJVoiceMode
        self.smartDJDefaultVibe = smartDJDefaultVibe
    }

    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> PortableBackupDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PortableBackupDocument.self, from: data)
        guard decoded.schemaVersion <= currentSchemaVersion else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Unsupported backup schema version \(decoded.schemaVersion)")
            )
        }
        return decoded
    }
}
