#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

#include "BreezeDspCore.h"

NS_ASSUME_NONNULL_BEGIN

/// Real-time safe Objective-C++ bridge hosting the 4-channel C++17 procedural ambient sound synthesizer
/// for direct attachment to an `AVAudioSourceNode` inside the shared `AVAudioEngine`.
/// The rendered callback strictly executes pure C functions with zero allocations, zero locks,
/// and zero Objective-C or Swift runtime overhead.
@interface BreezeAmbientSynthHost : NSObject

/// Initializes the procedural ambient synthesizer at the given sample rate.
- (instancetype)initWithSampleRate:(double)sampleRate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Current configured synthesizer sample rate.
@property (nonatomic, readonly) double configuredSampleRate;

/// Reconfigures the synthesizer sample rate and resets internal filter states.
/// Must be called outside the real-time audio render thread.
- (void)configureSampleRate:(double)sampleRate;

/// Resets internal noise filters and envelopes without deallocating memory.
- (void)reset;

/// Lock-free atomic parameter update from any control thread.
- (void)updateParams:(BreezeAmbientParams)params;

/// Marks the host inactive so any in-flight render callback outputs silence immediately.
- (void)invalidate;

/// Returns a pure C++-backed `AVAudioSourceNodeRenderBlock` safe for real-time audio rendering.
- (AVAudioSourceNodeRenderBlock)makeRealtimeRenderBlock;

/// Convenience factory creating an `AVAudioSourceNode` bound to this host's real-time render block.
- (AVAudioSourceNode *)makeSourceNodeWithFormat:(AVAudioFormat *)format;

@end

NS_ASSUME_NONNULL_END
