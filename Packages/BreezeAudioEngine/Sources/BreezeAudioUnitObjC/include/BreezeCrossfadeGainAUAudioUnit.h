#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

/// Lightweight, zero-allocation real-time AUv3 gain/envelope node placed per playback deck
/// upstream of the shared deck mixer to deliver sample-accurate 64-bit equal-power crossfades
/// (`sin(t * pi/2)` / `cos(t * pi/2)`), anti-pop fade-ins, and held-zero drain tails on the audio thread.
/// In its default unity state, audio passes through bit-exactly with zero CPU overhead.
@interface BreezeCrossfadeGainAUAudioUnit : AUAudioUnit

/// Unique AudioComponentDescription for registering and instantiating this deck gain AUv3.
@property (class, nonatomic, readonly) AudioComponentDescription componentDescription;

/// Registers the AUv3 subclass once per process with AudioToolbox.
+ (void)registerAudioUnitComponent NS_SWIFT_NAME(registerComponent());

/// Lock-free query returning YES when this deck is currently running an active ramp or held-zero state.
@property (nonatomic, readonly) BOOL isEnvelopeActive;

/// Lock-free query returning the most recent linear gain applied on the audio thread (0.0 .. 1.0).
@property (nonatomic, readonly) float currentLinearGain;

/// Arms a sample-accurate 64-bit equal-power fade-in (`sin(t * pi/2)`) from 0 to 1.
- (void)armEqualPowerFadeInMs:(int32_t)durationMs
    NS_SWIFT_NAME(armEqualPowerFadeIn(durationMs:));

/// Arms a sample-accurate 64-bit equal-power fade-out (`cos(t * pi/2)`) from current gain to held-zero.
- (void)armEqualPowerFadeOutMs:(int32_t)durationMs
    NS_SWIFT_NAME(armEqualPowerFadeOut(durationMs:));

/// Arms a short raised-cosine fade from current gain to unity (e.g. 24-60ms anti-pop or crossfade cancel recovery).
- (void)armSmoothRestoreToUnityMs:(int32_t)durationMs
    NS_SWIFT_NAME(armSmoothRestoreToUnity(durationMs:));

/// Immediately holds output at exact zero (0.0) without clicks (used for silent standby priming or post-fadeout drain).
- (void)setHeldZero NS_SWIFT_NAME(setHeldZero());

/// Immediately restores exact unity (1.0) pass-through with zero sample modification.
- (void)resetToUnity NS_SWIFT_NAME(resetToUnity());

@end

NS_ASSUME_NONNULL_END
