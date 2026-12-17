import Foundation
import Observation
import SwiftUI
import BreezeCore

// MARK: - BreezeAppLanguageMode

/// In-app UI language mode supporting instant Chinese/English runtime switching without restarting.
public enum BreezeAppLanguageMode: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case followSystem = "SYSTEM"
    case chinese = "ZH"
    case english = "EN"

    public var id: String { rawValue }

    /// Localized display label for language picker rows.
    public func label(isEnglish: Bool) -> String {
        switch self {
        case .followSystem:
            return isEnglish ? "Follow System" : "跟随系统"
        case .chinese:
            return isEnglish ? "Simplified Chinese" : "简体中文"
        case .english:
            return "English"
        }
    }

    /// Resolves whether the English UI should be rendered for this mode.
    public func resolveIsEnglish() -> Bool {
        switch self {
        case .followSystem:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("en") ?? false
        case .chinese:
            return false
        case .english:
            return true
        }
    }
}

// MARK: - BreezeLanguageManager (@Observable @MainActor)

/// Centralized, App-Group-persisted UI language runtime manager shared across the main app and WidgetKit.
/// Extension-safe: avoids app-only singleton APIs so this target compiles cleanly with `APPLICATION_EXTENSION_API_ONLY = YES`.
@Observable
@MainActor
public final class BreezeLanguageManager {
    public enum StorageKey {
        public static let languageMode = "breeze_app_language_mode"
    }

    public static let shared = BreezeLanguageManager()

    @ObservationIgnored
    private let defaults: UserDefaults

    /// Optional host callback invoked when the active language mode changes (e.g., to reload WidgetKit timelines).
    @ObservationIgnored
    public var onLanguageChangedForWidgets: (@MainActor () -> Void)?

    public var languageMode: BreezeAppLanguageMode {
        didSet {
            guard oldValue != languageMode else { return }
            defaults.set(languageMode.rawValue, forKey: StorageKey.languageMode)
            onLanguageChangedForWidgets?()
        }
    }

    public var isEnglish: Bool {
        languageMode.resolveIsEnglish()
    }

    public func text(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    private nonisolated static func resolveSharedOrStandardDefaults(custom: UserDefaults?) -> UserDefaults {
        if let custom {
            return custom
        }
        let groupID = BreezeBuildInfo.resolvedAppGroupIdentifier()
        if AtomicFileStore.resolveAppGroupContainerURL(identifier: groupID) != nil,
           let shared = UserDefaults(suiteName: groupID) {
            return shared
        }
        return .standard
    }

    public init(userDefaults: UserDefaults? = nil) {
        let store = Self.resolveSharedOrStandardDefaults(custom: userDefaults)
        self.defaults = store

        if let raw = store.string(forKey: StorageKey.languageMode),
           let parsed = BreezeAppLanguageMode(rawValue: raw) {
            self.languageMode = parsed
        } else {
            self.languageMode = .followSystem
        }
    }

    /// Reads the persisted `BreezeAppLanguageMode` synchronously from App Group storage (for WidgetKit extensions).
    public nonisolated static func readSharedLanguageMode(userDefaults: UserDefaults? = nil) -> BreezeAppLanguageMode {
        let store = resolveSharedOrStandardDefaults(custom: userDefaults)
        guard let raw = store.string(forKey: StorageKey.languageMode),
              let parsed = BreezeAppLanguageMode(rawValue: raw) else {
            return .followSystem
        }
        return parsed
    }
}

// MARK: - SwiftUI Environment Keys & Top-Level Helper

private struct BreezeIsEnglishUIKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct BreezeLanguageModeKey: EnvironmentKey {
    static let defaultValue: BreezeAppLanguageMode = .followSystem
}

public extension EnvironmentValues {
    /// Active resolved bilingual UI flag (`true` for English, `false` for Simplified Chinese).
    var breezeIsEnglishUI: Bool {
        get { self[BreezeIsEnglishUIKey.self] }
        set { self[BreezeIsEnglishUIKey.self] = newValue }
    }

    /// Active user-selected `BreezeAppLanguageMode` preference.
    var breezeLanguageMode: BreezeAppLanguageMode {
        get { self[BreezeLanguageModeKey.self] }
        set { self[BreezeLanguageModeKey.self] = newValue }
    }
}

/// Top-level convenience bilingual copy selector.
public func breezeText(_ zh: String, _ en: String, isEnglish: Bool) -> String {
    isEnglish ? en : zh
}
