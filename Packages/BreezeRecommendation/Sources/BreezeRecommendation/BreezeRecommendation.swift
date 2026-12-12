import Foundation
import BreezeCore
import BreezeKugouKit

/// Configuration baseline for the hybrid on-device + cloud recommendation engine.
public struct BreezeRecommendationDefaults: Sendable, Equatable {
    public let banditHalfLifeDays: Double
    public let mmrDiversityDimensions: Int
    public let feedbackDebounceMilliseconds: Int

    public init(
        banditHalfLifeDays: Double = 14.0,
        mmrDiversityDimensions: Int = 4,
        feedbackDebounceMilliseconds: Int = 400
    ) {
        self.banditHalfLifeDays = banditHalfLifeDays
        self.mmrDiversityDimensions = mmrDiversityDimensions
        self.feedbackDebounceMilliseconds = feedbackDebounceMilliseconds
    }
}

/// Entrypoint namespace for `BreezeRecommendation`.
public enum BreezeRecommendationModule: Sendable {
    public static let moduleName = "BreezeRecommendation"
    public static let defaults = BreezeRecommendationDefaults()
    public static let upstreamProtocolAppID = KugouProtocolConstants.appID
    public static let coreModuleName = BreezeCoreModule.moduleName
}

/// Unified composition root wiring the hybrid recommendation stack for SwiftUI stores and background coordinators.
public final class BreezeRecommendationCoordinator: Sendable {
    public let preferenceRepository: RecommendationPreferenceRepository
    public let tasteProfileRepository: PersonalTasteProfileRepository
    public let tagMetadataCache: SongTagMetadataCache
    public let feedbackBridge: PersonalFmFeedbackBridge
    public let engine: PersonalRecommendationEngine
    public let cloudDataSource: (any RecommendationCloudDataSource)?

    public init(
        cloudClient: KugouClient? = nil,
        cloudDataSource: (any RecommendationCloudDataSource)? = nil,
        storageBaseDirectory: URL? = nil,
        defaults: BreezeRecommendationDefaults = BreezeRecommendationModule.defaults
    ) {
        let prefStore: AtomicFileStore
        let tasteStore: AtomicFileStore
        let tagStore: AtomicFileStore
        if let base = storageBaseDirectory {
            prefStore = AtomicFileStore(baseDirectory: base.appendingPathComponent("RecommendationPrefs", isDirectory: true))
            tasteStore = AtomicFileStore(baseDirectory: base.appendingPathComponent("PersonalTasteProfile", isDirectory: true))
            tagStore = AtomicFileStore(baseDirectory: base.appendingPathComponent("Recommendation", isDirectory: true))
        } else {
            prefStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/RecommendationPrefs"))
            tasteStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/PersonalTasteProfile"))
            tagStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Recommendation"))
        }

        let prefRepo = RecommendationPreferenceRepository(
            store: prefStore,
            debounceMilliseconds: defaults.feedbackDebounceMilliseconds
        )
        let tasteRepo = PersonalTasteProfileRepository(store: tasteStore)
        let tagCache = SongTagMetadataCache(store: tagStore)
        let bridge = PersonalFmFeedbackBridge(
            preferenceRepo: prefRepo,
            tasteProfileRepo: tasteRepo,
            tagCache: tagCache,
            cloudClient: cloudClient
        )

        self.preferenceRepository = prefRepo
        self.tasteProfileRepository = tasteRepo
        self.tagMetadataCache = tagCache
        self.feedbackBridge = bridge
        self.engine = PersonalRecommendationEngine()
        self.cloudDataSource = cloudDataSource ?? cloudClient.map { KugouRecommendationCloudDataSource(cloudClient: $0) }
    }
}
