import Foundation

/// The first published release of this fork, independent of networking and preferences.
public struct AppUpdate: Decodable, Hashable, Sendable {
    public let version: String
    public let buildVersion: String
    public let localizedDescription: String

    public static let sourceURL = URL(string: "https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/updates/channel.json")!
    private static let bundleIdentifier = "com.music.bitchord"
    public static let downloadURL = URL(string: "https://github.com/Ixznixh/BitChord-iOS/releases")!

    /// The publisher verifies and names each IPA using its numeric version and build. Derive
    /// the exact trusted fork URL, rather than accepting arbitrary install URLs from the feed.
    public var releaseIPAURL: URL? {
        guard let versionParts = try? Self.components(version), !versionParts.prerelease,
              let buildParts = try? Self.components(buildVersion), !buildParts.prerelease else { return nil }
        return Self.downloadURL
            .appendingPathComponent("download")
            .appendingPathComponent("v\(version)-build\(buildVersion)")
            .appendingPathComponent("BitChord-\(version)-\(buildVersion).ipa")
    }

    /// Prefer SideStore, then AltStore Classic (including its legacy scheme). These URLs hand
    /// the verified release to the sideloader; it owns any signing and installation prompts.
    public var sideloaderInstallURLs: [URL] {
        guard let ipa = releaseIPAURL else { return [] }
        return ["sidestore", "altstore-classic", "altstore"].compactMap { scheme in
            var components = URLComponents()
            components.scheme = scheme
            components.host = "install"
            components.queryItems = [URLQueryItem(name: "url", value: ipa.absoluteString)]
            return components.url
        }
    }

    public static func available(
        in data: Data, currentVersion: String, currentBuild: String
    ) throws -> AppUpdate? {
        let source = try JSONDecoder().decode(Source.self, from: data)
        guard let app = source.apps.first(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            throw SourceError.invalidRelease
        }
        // An empty independent channel is intentional until a build is validated and published.
        guard let release = app.versions.first else { return nil }
        let versionOrder = try compare(release.version, currentVersion)
        let buildOrder = try compare(release.buildVersion, currentBuild)
        guard versionOrder == .orderedDescending ||
                (versionOrder == .orderedSame && buildOrder == .orderedDescending) else { return nil }
        return release
    }

    /// Nonisolated async work uses the generic executor in the project's Swift 5 language mode.
    public static func fetch(
        currentVersion: String, currentBuild: String,
        session: URLSession = BitChordHTTP.session
    ) async throws -> AppUpdate? {
        let (data, response) = try await session.data(from: sourceURL)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw SourceError.badResponse
        }
        return try available(in: data, currentVersion: currentVersion, currentBuild: currentBuild)
    }

    private struct Source: Decodable {
        let apps: [App]
        struct App: Decodable {
            let bundleIdentifier: String
            let versions: [AppUpdate]
        }
    }

    private enum SourceError: Error {
        case invalidRelease, badResponse
    }

    private static func compare(_ lhs: String, _ rhs: String) throws -> ComparisonResult {
        let left = try components(lhs)
        let right = try components(rhs)
        for index in 0..<max(left.numbers.count, right.numbers.count) {
            let a = index < left.numbers.count ? left.numbers[index] : 0
            let b = index < right.numbers.count ? right.numbers[index] : 0
            if a != b { return a > b ? .orderedDescending : .orderedAscending }
        }
        if left.prerelease != right.prerelease {
            return left.prerelease ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    private static func components(_ value: String) throws -> (numbers: [Int], prerelease: Bool) {
        let parts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numeric = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let numbers = numeric.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(part)
        }
        guard numbers.count == numeric.count, !numbers.isEmpty,
              parts.count == 1 || !parts[1].isEmpty else { throw SourceError.invalidRelease }
        return (numbers, parts.count > 1)
    }
}
