import Foundation

/// Code compiled into the app, the widget extension and the Share Extension.
enum SharedConstants {
    /// The App Group the project declares for the app and its extensions.
    static let declaredAppGroup = "group.com.music.bitchord"

    /// The App Group this install was actually signed with, shared by the app and its extensions (the
    /// now-playing snapshot, the share inbox). A sideloader re-signs under its own team and renames
    /// the group (AltStore, SideStore and iloader append the team id), and a group the process isn't
    /// entitled to still opens a `UserDefaults` suite, just a private one: the app wrote the widget's
    /// snapshot where the widget could never read it, and the widget sat on "Nothing played yet".
    static let appGroup = effectiveAppGroup

    /// The first of `signed` (the groups in this bundle's provisioning profile, which every re-signer
    /// writes) then `altStore` (AltStore's record of its rename) that is ours; else the profile's only
    /// group, however a re-signer named it; else the declared one.
    static func resolveAppGroup(signed: [String]?, altStore: [String]?) -> String {
        ((signed ?? []) + (altStore ?? [])).first { $0 == declaredAppGroup || $0.hasPrefix(declaredAppGroup + ".") }
            ?? (signed?.count == 1 ? signed?.first : nil)
            ?? declaredAppGroup
    }

    /// The App Groups in `embedded.mobileprovision`: a signed plist inside a CMS envelope, whose XML
    /// is stored as plain text. Nil for an App Store build, which carries no profile.
    static func provisionedAppGroups(profile url: URL? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")) -> [String]? {
        guard let url, let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return nil }
        return entitlements["com.apple.security.application-groups"] as? [String]
    }

    /// Effective App Group resolved at runtime. SideStore and AltStore re-sign apps with a Personal
    /// Team ID suffix (e.g. `group.com.music.bitchord.<TEAMID>`), which is recorded in
    /// `embedded.mobileprovision` and mirrored in `Bundle.main.bundleIdentifier`.
    static let effectiveAppGroup: String = resolveAppGroup()

    /// The app's own URL scheme (`CFBundleURLSchemes` in BitChord-Info.plist).
    static let urlScheme = "bitchord"

    /// Opens the app without expanding the full Now Playing player (widget tap target).
    static let openAppURL = URL(string: "bitchord://app")!

    /// Opens the full player: `bitchord://player`.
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
        if let groups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { candidates.append(contentsOf: groups) }
        if let bundleID = bundle.bundleIdentifier {
            let base = stripExtensionSuffix(from: bundleID)
            if base != "com.music.bitchord" {
                candidates.append("group.\(base)")
            }
        }
        candidates.append(declaredAppGroup)

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            if fileManager.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        return candidates.first ?? declaredAppGroup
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
