import Foundation

/// Code compiled into the app, the widget extension and the Share Extension.
enum SharedConstants {
    /// Upstream App Group identifier declared in entitlements.
    static let appGroup = "group.com.music.bitchord"

    /// Effective App Group resolved at runtime. SideStore and AltStore re-sign apps with a Personal
    /// Team ID suffix (e.g. `group.com.music.bitchord.<TEAMID>`), which is recorded in
    /// `embedded.mobileprovision` and mirrored in `Bundle.main.bundleIdentifier`.
    static let effectiveAppGroup: String = resolveAppGroup()

    /// The app's own URL scheme (`CFBundleURLSchemes` in BitChord-Info.plist).
    static let urlScheme = "bitchord"

    /// Opens the full player: the widget's tap target (Android's `PlayerDeepLink.EXTRA_OPEN_PLAYER`).
    static let openPlayerURL = URL(string: "bitchord://player")!

    /// The class the app registers under this Objective-C name to serve the widget's buttons and
    /// Siri. Looked up at run time because the widget and Share Extension are compiled from the same
    /// Shared sources but don't contain it (see ``SystemIntentBridge``).
    static let intentHandlerClassName = "BitChordSystemIntentHandler"

    static func resolveAppGroup(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> String {
        var candidates: [String] = []
        if let provisionURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
           let groups = appGroups(inProvisioningProfileAt: provisionURL) {
            candidates.append(contentsOf: groups)
        }
        if let bundleID = bundle.bundleIdentifier {
            let base = stripExtensionSuffix(from: bundleID)
            if base != "com.music.bitchord" {
                candidates.append("group.\(base)")
            }
        }
        candidates.append(appGroup)

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            if fileManager.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        return candidates.first ?? appGroup
    }

    static func appGroups(inProvisioningProfileAt url: URL) -> [String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return appGroups(inProvisioningProfileData: data)
    }

    static func appGroups(inProvisioningProfileData data: Data) -> [String]? {
        let startMarker = Data("<plist".utf8)
        let endMarker = Data("</plist>".utf8)
        guard let startRange = data.range(of: startMarker),
              let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) else {
            return nil
        }
        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return nil
        }
        return groups.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func stripExtensionSuffix(from bundleID: String) -> String {
        for suffix in [".widget", ".share"] where bundleID.hasSuffix(suffix) {
            return String(bundleID.dropLast(suffix.count))
        }
        return bundleID
    }
}
