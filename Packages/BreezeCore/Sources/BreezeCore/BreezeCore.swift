import Foundation

/// Global build metadata and platform constants shared across BreezeMusic targets and extensions.
public enum BreezeBuildInfo: Sendable {
    public static let appDisplayName = "微风音乐"
    public static let appVersion = "2.0.0"
    public static let buildNumber = 1
    public static let bundleIdentifier = "com.concept.music.ios"
    public static let appGroupIdentifier = "group.com.concept.music.ios"
    public static let urlScheme = "breezemusic"
    public static let vipRefreshTaskIdentifier = "com.concept.music.ios.vip.refresh"
    public static let recognizeShortcutType = "com.concept.music.ios.shortcut.recognize"
    public static let repositoryOwner = "reneryi7"
    public static let repositoryName = "BreezeMusic-iOS"
    public static let licenseIdentifier = "GPL-3.0"

    /// Resolves the active App Group identifier, honoring dynamic Info.plist injection and
    /// AltStore / SideStore / Sideloadly bundle-identifier resigning suffixes.
    public static func resolvedAppGroupIdentifier(bundle: Bundle = .main) -> String {
        var injectedCandidate: String?
        if let injected = bundle.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String {
            let trimmed = injected.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                injectedCandidate = trimmed
            }
        }

        var derivedFromBundleId: String?
        if let rawBundleId = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawBundleId.isEmpty {
            var hostBundleId = rawBundleId
            for extSuffix in [".widgets", ".share", ".BreezeWidgets", ".BreezeShareExtension"] {
                if hostBundleId.hasSuffix(extSuffix) {
                    hostBundleId = String(hostBundleId.dropLast(extSuffix.count))
                    break
                }
            }
            let candidate = hostBundleId.hasPrefix("group.") ? hostBundleId : "group.\(hostBundleId)"
            if candidate != appGroupIdentifier {
                derivedFromBundleId = candidate
            }
        }

        var orderedCandidates: [String] = []
        for item in [derivedFromBundleId, injectedCandidate, appGroupIdentifier] {
            if let item, !orderedCandidates.contains(item) {
                orderedCandidates.append(item)
            }
        }

        let fm = FileManager.default
        for candidate in orderedCandidates {
            if fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }

        return injectedCandidate ?? appGroupIdentifier
    }
}

/// Entrypoint namespace for the BreezeCore foundation package.
public enum BreezeCoreModule: Sendable {
    public static let moduleName = "BreezeCore"
    public static let minimumIOSVersion = "17.0"
}
