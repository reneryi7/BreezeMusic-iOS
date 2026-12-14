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

    /// Resolves the active App Group identifier, honoring AltStore / SideStore `ALTAppGroups`,
    /// dynamic `AppGroupIdentifier` Info.plist injection, and resigned `.app` / `.appex` bundle
    /// identifier suffixes while avoiding false positives on `.xctest` bundles in iOS Simulator.
    public static func resolvedAppGroupIdentifier(bundle: Bundle = .main) -> String {
        var altGroupCandidates: [String] = []
        if let altGroups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            for raw in altGroups {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !altGroupCandidates.contains(trimmed) {
                    altGroupCandidates.append(trimmed)
                }
            }
        }

        var injectedCandidate: String?
        if let injected = bundle.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String {
            let trimmed = injected.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                injectedCandidate = trimmed
            }
        }
        let nonDefaultInjected = (injectedCandidate != nil && injectedCandidate != appGroupIdentifier)
            ? injectedCandidate
            : nil

        let derivedFromBundleId = deriveResignedAppGroup(from: bundle)

        var orderedCandidates: [String] = []
        func appendUnique(_ value: String?) {
            guard let value, !value.isEmpty, !orderedCandidates.contains(value) else { return }
            orderedCandidates.append(value)
        }

        for alt in altGroupCandidates {
            appendUnique(alt)
        }
        appendUnique(nonDefaultInjected)
        appendUnique(derivedFromBundleId)
        appendUnique(injectedCandidate)
        appendUnique(appGroupIdentifier)

        #if targetEnvironment(simulator)
        // iOS Simulator does not enforce App Group entitlements in `containerURL(forSecurityApplicationGroupIdentifier:)`,
        // returning non-nil for arbitrary identifiers. Prefer explicit metadata & resigned app/extension bundles directly.
        return orderedCandidates.first ?? appGroupIdentifier
        #else
        let fm = FileManager.default
        for candidate in orderedCandidates {
            if fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }

        return altGroupCandidates.first ?? injectedCandidate ?? appGroupIdentifier
        #endif
    }

    private static func deriveResignedAppGroup(from bundle: Bundle) -> String? {
        let ext = bundle.bundleURL.pathExtension.lowercased()
        guard ext == "app" || ext == "appex" else {
            return nil
        }
        guard let rawBundleId = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBundleId.isEmpty else {
            return nil
        }
        let lower = rawBundleId.lowercased()
        guard !lower.hasSuffix("tests"), !lower.contains(".xctest") else {
            return nil
        }
        return deriveAppGroupIdentifier(fromBundleIdentifier: rawBundleId)
    }

    internal static func deriveAppGroupIdentifier(fromBundleIdentifier rawBundleId: String) -> String? {
        let trimmed = rawBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var hostBundleId = trimmed
        let extensionMarkers = [".widgets", ".share", ".BreezeWidgets", ".BreezeShareExtension"]
        var stripped = false
        for marker in extensionMarkers {
            if hostBundleId.hasSuffix(marker) {
                hostBundleId = String(hostBundleId.dropLast(marker.count))
                stripped = true
                break
            }
        }
        if !stripped {
            for marker in extensionMarkers {
                let infix = "\(marker)."
                if let range = hostBundleId.range(of: infix) {
                    hostBundleId.removeSubrange(range.lowerBound ..< hostBundleId.index(before: range.upperBound))
                    break
                }
            }
        }

        let candidate = hostBundleId.hasPrefix("group.") ? hostBundleId : "group.\(hostBundleId)"
        return candidate == appGroupIdentifier ? nil : candidate
    }
}

/// Entrypoint namespace for the BreezeCore foundation package.
public enum BreezeCoreModule: Sendable {
    public static let moduleName = "BreezeCore"
    public static let minimumIOSVersion = "17.0"
}
