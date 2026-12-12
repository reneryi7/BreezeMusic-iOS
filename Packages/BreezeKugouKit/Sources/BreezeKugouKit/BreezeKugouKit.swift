import Foundation
import BreezeCore

/// Protocol constants for the pure-Swift direct client-side Kugou Concept Edition stack.
public enum KugouProtocolConstants: Sendable {
    public static let appID = 3116
    public static let clientVersion = 11440
    public static let verificationURLScheme = "breeze-verify"
    public static let verificationAssetHost = "appassets"
    public static let verificationBridgeHandlerName = "VerificationBridge"
}

/// Entrypoint namespace for BreezeKugouKit (implemented in Phase 1).
public enum BreezeKugouKitModule: Sendable {
    public static let moduleName = "BreezeKugouKit"
    public static let hostAppVersion = BreezeBuildInfo.appVersion
}
