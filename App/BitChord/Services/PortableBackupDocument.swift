import Foundation
import PlaybackQueue
import SwiftUI
import UniformTypeIdentifiers

/// Zero-cost portable backup payload (Files / iCloud Drive document export) for user EQ presets,
/// per-headphone device mappings, and Smart DJ preferences. Requires no paid entitlements or OAuth.
struct PortableBackupDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var customEQPresets: [CustomEqualizerPreset]
    var smartDJVoiceMode: SmartDJVoiceMode
    var smartDJDefaultVibe: SmartDJVibe
    var deviceEQPresets: [String: UUID]?
    var smartDJMood: SmartDJMood?

    init(
        schemaVersion: Int = currentSchemaVersion,
        exportedAt: Date = Date(),
        customEQPresets: [CustomEqualizerPreset],
        smartDJVoiceMode: SmartDJVoiceMode,
        smartDJDefaultVibe: SmartDJVibe,
        deviceEQPresets: [String: UUID]? = nil,
        smartDJMood: SmartDJMood? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.customEQPresets = customEQPresets
        self.smartDJVoiceMode = smartDJVoiceMode
        self.smartDJDefaultVibe = smartDJDefaultVibe
        self.deviceEQPresets = deviceEQPresets
        self.smartDJMood = smartDJMood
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

/// SwiftUI `FileDocument` wrapper for exporting/importing `PortableBackupDocument` via Files.
struct PortableBackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
