import AVFoundation
import AudioToolbox
@_exported import BreezeAudioUnitObjC
import BreezeCore
import BreezeDspCore
import Foundation
import SFBAudioEngine

/// Entrypoint namespace for BreezeAudioEngine (SFBAudioEngine + AVAudioEngine + C++17 AUv3 DSP).
public enum BreezeAudioEngineModule: Sendable {
    public static let moduleName = "BreezeAudioEngine"
    public static let coreModuleName = BreezeCoreModule.moduleName

    /// Registers the custom real-time safe mastering & per-deck crossfade Audio Units with AudioToolbox.
    public static func registerMasteringAudioUnit() {
        BreezeMasteringAUAudioUnit.registerComponent()
        BreezeCrossfadeGainAUAudioUnit.registerComponent()
    }

    /// Component description for instantiating BreezeMasteringAUAudioUnit inside AVAudioEngine.
    public static var masteringComponentDescription: AudioComponentDescription {
        BreezeMasteringAUAudioUnit.componentDescription
    }

    /// Linked C++17 BreezeDspCore ABI version.
    public static var dspAbiVersion: UInt32 {
        breeze_dsp_abi_version()
    }

    /// Combined PCM and DSD file extensions supported via SFBAudioEngine.
    public static var supportedDecoderExtensions: Set<String> {
        AudioDecoder.supportedPathExtensions.union(DSDDecoder.supportedPathExtensions)
    }

    /// Instantiates the custom mastering AUv3 directly for unit verification or graph attachment.
    public static func makeMasteringAudioUnit() throws -> BreezeMasteringAUAudioUnit {
        registerMasteringAudioUnit()
        return try BreezeMasteringAUAudioUnit(
            componentDescription: masteringComponentDescription,
            options: []
        )
    }

    /// Instantiates the real-time safe 4-channel procedural ambient synthesizer host.
    public static func makeAmbientSynthHost(sampleRate: Double = 48_000.0) -> BreezeAmbientSynthHost {
        BreezeAmbientSynthHost(sampleRate: sampleRate)
    }
}
