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

    /// Resolves the active App Group identifier, honoring dynamic Info.plist injection when sideloaded.
    public static func resolvedAppGroupIdentifier(bundle: Bundle = .main) -> String {
        if let injected = bundle.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String {
            let trimmed = injected.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return appGroupIdentifier
    }
}

/// Entrypoint namespace for the BreezeCore foundation package.
public enum BreezeCoreModule: Sendable {
    public static let moduleName = "BreezeCore"
    public static let minimumIOSVersion = "17.0"
}
