#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

#include "BreezeDspCore.h"

NS_ASSUME_NONNULL_BEGIN

/// Real-time safe Audio Unit v3 node wrapping the C++17 64-bit Pure LTI mastering DSP kernel.
/// All real-time render callbacks strictly avoid heap allocations, mutex locks, and ObjC/Swift dispatch.
@interface BreezeMasteringAUAudioUnit : AUAudioUnit

/// Unique AudioComponentDescription used to register and instantiate this node in AVAudioEngine.
@property (class, nonatomic, readonly) AudioComponentDescription componentDescription;

/// Registers the AUv3 subclass once per process with AudioToolbox.
+ (void)registerAudioUnitComponent;

/// Exposes the linked C++17 BreezeDspCore ABI version.
@property (nonatomic, readonly) uint32_t dspAbiVersion;

/// Lock-free hard bypass toggle applied directly on the audio render thread.
@property (nonatomic, assign) BOOL dspBypassed;

/// Lock-free query indicating whether the DSP kernel is currently in zero-modification pure bypass.
@property (nonatomic, readonly) BOOL isPureBypass;

/// Lock-free toggle for tri-band rhythm telemetry extraction (disable during off-screen/background pure bypass).
@property (nonatomic, assign) BOOL telemetryEnabled;

/// Active configured sample rate of the underlying DSP engine.
@property (nonatomic, readonly) double configuredSampleRate;

/// Lock-free atomic submission of the complete 38-field BreezeDspParams snapshot from any thread.
- (void)updateDspParams:(BreezeDspParams)params;

/// Lock-free read of the latest tri-band rhythm telemetry snapshot (Low / Mid / High in 0..1).
- (BreezeDspRhythmTelemetry)readTelemetry;

/// Resets internal filter delay lines and reverb buffers without releasing allocated memory.
- (void)resetDspState;

/// Precomputes and lock-free publishes a stereo/mono impulse response (.irs/.wav) off the audio thread.
- (BOOL)setImpulseResponseLeft:(const float *)leftTaps
                         right:(const float * _Nullable)rightTaps
                         count:(uint32_t)tapCount
                    sampleRate:(double)irSampleRateHz
    NS_SWIFT_NAME(setImpulseResponse(left:right:count:sampleRate:));

/// Clears the active impulse response without blocking the real-time audio thread.
- (void)clearImpulseResponse;

/// Lock-free query indicating whether a valid impulse response is currently loaded.
@property (nonatomic, readonly) BOOL hasImpulseResponse;

/// Requests a sample-accurate raised-cosine anti-pop fade-in (20..160 ms) on the audio thread.
- (void)requestAntiPopFadeInMs:(int32_t)durationMs
    NS_SWIFT_NAME(requestAntiPopFadeIn(durationMs:));

/// Arms a sample-accurate 64-bit equal-power crossfade envelope on the audio thread.
- (void)armCrossfadeGainFadeIn:(BOOL)fadeIn durationMs:(int32_t)durationMs
    NS_SWIFT_NAME(armCrossfadeGain(fadeIn:durationMs:));

/// Immediately restores unity gain on the crossfade envelope.
- (void)clearCrossfadeGain;

/// Computes the analytical 10-band PEQ + HPF/LPF magnitude response curve (in dB) for UI rendering.
+ (void)computePeqResponseWithParams:(BreezeDspParams)params
                          sampleRate:(double)sampleRate
                       frequenciesHz:(const float *)frequenciesHz
                      outMagnitudeDb:(float *)outMagnitudeDb
                               count:(uint32_t)count;

@end

NS_ASSUME_NONNULL_END
