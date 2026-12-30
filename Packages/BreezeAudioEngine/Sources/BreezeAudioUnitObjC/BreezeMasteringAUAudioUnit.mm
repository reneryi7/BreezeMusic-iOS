#import "BreezeMasteringAUAudioUnit.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <vector>

namespace {

constexpr OSType kBreezeMasteringSubType = 'bzm1';
constexpr OSType kBreezeMasteringManufacturer = 'BrzM';
constexpr UInt32 kBreezeMasteringVersion = 0x00020000;

/// Heap-owned lifetime guard shared between the AUv3 object and its C++ render block.
/// The audio thread only reads raw pointers & atomics (zero ARC, zero locks, zero heap allocations).
struct MasteringRenderContext {
    BreezeDspEngineHandle handle = nullptr;
    std::atomic<bool> active{true};
    std::atomic<double> configuredSampleRate{48000.0};
    std::atomic<AUAudioFrameCount> allocatedMaxFrames{4096};
    std::vector<float> scratchLeft;
    std::vector<float> scratchRight;

    explicit MasteringRenderContext(double initialSampleRate, AUAudioFrameCount initialMaxFrames = 4096)
        : handle(breeze_dsp_create(initialSampleRate)),
          active(true),
          configuredSampleRate(initialSampleRate),
          allocatedMaxFrames(initialMaxFrames),
          scratchLeft(initialMaxFrames, 0.0f),
          scratchRight(initialMaxFrames, 0.0f) {}

    ~MasteringRenderContext() noexcept {
        active.store(false, std::memory_order_release);
        if (handle != nullptr) {
            breeze_dsp_destroy(handle);
            handle = nullptr;
        }
    }

    MasteringRenderContext(const MasteringRenderContext &) = delete;
    MasteringRenderContext &operator=(const MasteringRenderContext &) = delete;
};

} // namespace

@implementation BreezeMasteringAUAudioUnit {
    AUAudioUnitBus *_inputBus;
    AUAudioUnitBus *_outputBus;
    AUAudioUnitBusArray *_inputBusArray;
    AUAudioUnitBusArray *_outputBusArray;

    std::shared_ptr<MasteringRenderContext> _context;
}

+ (AudioComponentDescription)componentDescription {
    AudioComponentDescription desc = {0};
    desc.componentType = kAudioUnitType_Effect;
    desc.componentSubType = kBreezeMasteringSubType;
    desc.componentManufacturer = kBreezeMasteringManufacturer;
    desc.componentFlags = 0;
    desc.componentFlagsMask = 0;
    return desc;
}

+ (void)registerAudioUnitComponent {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [AUAudioUnit registerSubclass:self
               asComponentDescription:[self componentDescription]
                                 name:@"BreezeMusic: 64-bit Pure LTI Mastering DSP"
                              version:kBreezeMasteringVersion];
    });
}

- (instancetype)initWithComponentDescription:(AudioComponentDescription)componentDescription
                                     options:(AudioComponentInstantiationOptions)options
                                       error:(NSError * _Nullable __autoreleasing *)outError {
    self = [super initWithComponentDescription:componentDescription options:options error:outError];
    if (!self) {
        return nil;
    }

    AVAudioFormat *defaultFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000.0 channels:2];
    if (!defaultFormat) {
        if (outError) {
            *outError = [NSError errorWithDomain:NSOSStatusErrorDomain
                                            code:kAudioUnitErr_FormatNotSupported
                                        userInfo:nil];
        }
        return nil;
    }

    _inputBus = [[AUAudioUnitBus alloc] initWithFormat:defaultFormat error:outError];
    if (!_inputBus) {
        return nil;
    }
    _outputBus = [[AUAudioUnitBus alloc] initWithFormat:defaultFormat error:outError];
    if (!_outputBus) {
        return nil;
    }

    _inputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                            busType:AUAudioUnitBusTypeInput
                                                             busses:@[_inputBus]];
    _outputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                             busType:AUAudioUnitBusTypeOutput
                                                              busses:@[_outputBus]];

    _context = std::make_shared<MasteringRenderContext>(defaultFormat.sampleRate, 4096);
    self.maximumFramesToRender = 4096;

    return self;
}

- (void)dealloc {
    if (_context) {
        _context->active.store(false, std::memory_order_release);
    }
}

- (AUAudioUnitBusArray *)inputBusses {
    return _inputBusArray;
}

- (AUAudioUnitBusArray *)outputBusses {
    return _outputBusArray;
}

- (BOOL)canProcessInPlace {
    return YES;
}

- (uint32_t)dspAbiVersion {
    return breeze_dsp_abi_version();
}

- (BOOL)dspBypassed {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    return breeze_dsp_is_bypassed(handle) ? YES : NO;
}

- (void)setDspBypassed:(BOOL)dspBypassed {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    breeze_dsp_set_bypass(handle, dspBypassed ? true : false);
}

- (BOOL)isPureBypass {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    return breeze_dsp_is_pure_bypass(handle) ? YES : NO;
}

- (BOOL)telemetryEnabled {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    return breeze_dsp_is_telemetry_enabled(handle) ? YES : NO;
}

- (void)setTelemetryEnabled:(BOOL)telemetryEnabled {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    breeze_dsp_set_telemetry_enabled(handle, telemetryEnabled ? true : false);
}

- (double)configuredSampleRate {
    return _context ? _context->configuredSampleRate.load(std::memory_order_acquire) : 48000.0;
}

- (void)updateDspParams:(BreezeDspParams)params {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_update_params(handle, &params);
    }
}

- (BreezeDspRhythmTelemetry)readTelemetry {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    return breeze_dsp_read_telemetry(handle);
}

- (void)resetDspState {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_reset(handle);
    }
}

- (BOOL)setImpulseResponseLeft:(const float *)leftTaps
                         right:(const float * _Nullable)rightTaps
                         count:(uint32_t)tapCount
                    sampleRate:(double)irSampleRateHz {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle == nullptr) {
        return NO;
    }
    return breeze_dsp_set_impulse_response(handle, leftTaps, rightTaps, tapCount, irSampleRateHz) ? YES : NO;
}

- (void)clearImpulseResponse {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_clear_impulse_response(handle);
    }
}

- (BOOL)hasImpulseResponse {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    return breeze_dsp_has_impulse_response(handle) ? YES : NO;
}

- (void)requestAntiPopFadeInMs:(int32_t)durationMs {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_request_anti_pop_fade_in(handle, durationMs);
    }
}

- (void)armCrossfadeGainFadeIn:(BOOL)fadeIn durationMs:(int32_t)durationMs {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_arm_crossfade_gain(handle, fadeIn ? true : false, durationMs);
    }
}

- (void)clearCrossfadeGain {
    BreezeDspEngineHandle handle = _context ? _context->handle : nullptr;
    if (handle != nullptr) {
        breeze_dsp_clear_crossfade_gain(handle);
    }
}

+ (void)computePeqResponseWithParams:(BreezeDspParams)params
                          sampleRate:(double)sampleRate
                       frequenciesHz:(const float *)frequenciesHz
                      outMagnitudeDb:(float *)outMagnitudeDb
                               count:(uint32_t)count {
    breeze_dsp_compute_peq_response_db(&params, sampleRate, frequenciesHz, outMagnitudeDb, count);
}

- (BOOL)allocateRenderResourcesAndReturnError:(NSError * _Nullable __autoreleasing *)outError {
    if (_inputBus.format.channelCount != _outputBus.format.channelCount ||
        _outputBus.format.channelCount == 0 ||
        _outputBus.format.channelCount > 2) {
        if (outError) {
            *outError = [NSError errorWithDomain:NSOSStatusErrorDomain
                                            code:kAudioUnitErr_FormatNotSupported
                                        userInfo:nil];
        }
        return NO;
    }

    if (![super allocateRenderResourcesAndReturnError:outError]) {
        return NO;
    }

    const AUAudioFrameCount requiredFrames = std::max<AUAudioFrameCount>(self.maximumFramesToRender, 4096);

    if (_context) {
        if (requiredFrames > _context->scratchLeft.size()) {
            _context->scratchLeft.assign(requiredFrames, 0.0f);
            _context->scratchRight.assign(requiredFrames, 0.0f);
        }
        _context->allocatedMaxFrames.store(
            static_cast<AUAudioFrameCount>(_context->scratchLeft.size()),
            std::memory_order_release
        );
        if (_context->handle != nullptr) {
            const double sr = _outputBus.format.sampleRate;
            _context->configuredSampleRate.store(sr, std::memory_order_release);
            breeze_dsp_configure(_context->handle, sr);
        }
    }

    return YES;
}

- (void)deallocateRenderResources {
    [super deallocateRenderResources];
    if (_context) {
        if (_context->handle != nullptr) {
            breeze_dsp_reset(_context->handle);
        }
        std::fill(_context->scratchLeft.begin(), _context->scratchLeft.end(), 0.0f);
        std::fill(_context->scratchRight.begin(), _context->scratchRight.end(), 0.0f);
    }
}

- (AUInternalRenderBlock)internalRenderBlock {
    // Capture only C++ shared_ptr to the lifetime-safe C context (including pre-allocated scratch buffers).
    // Reading scratch pointers and maxFrames from ctx prevents both pre-allocation maxFrames==0 failures
    // and dangling pointers across sample-rate reconfigurations.
    // The real-time audio thread never invokes Objective-C messaging, Swift runtime, locks, or malloc/free.
    std::shared_ptr<MasteringRenderContext> ctx = _context;

    return ^AUAudioUnitStatus(
        AudioUnitRenderActionFlags *actionFlags,
        const AudioTimeStamp *timestamp,
        AVAudioFrameCount frameCount,
        NSInteger outputBusNumber,
        AudioBufferList *outputData,
        const AURenderEvent *realtimeEventListHead,
        AURenderPullInputBlock pullInputBlock
    ) {
        (void)outputBusNumber;
        (void)realtimeEventListHead;

        if (pullInputBlock == nullptr || outputData == nullptr) {
            return kAudioUnitErr_NoConnection;
        }
        const AUAudioFrameCount maxFrames = ctx
            ? ctx->allocatedMaxFrames.load(std::memory_order_acquire)
            : 0;
        if (frameCount > maxFrames) {
            return kAudioUnitErr_TooManyFramesToProcess;
        }

        float *scratchLeft = (ctx && !ctx->scratchLeft.empty()) ? ctx->scratchLeft.data() : nullptr;
        float *scratchRight = (ctx && !ctx->scratchRight.empty()) ? ctx->scratchRight.data() : nullptr;

        const UInt32 byteSize = frameCount * static_cast<UInt32>(sizeof(float));
        if (outputData->mNumberBuffers >= 1 && outputData->mBuffers[0].mData == nullptr && scratchLeft != nullptr) {
            outputData->mBuffers[0].mData = scratchLeft;
            outputData->mBuffers[0].mDataByteSize = byteSize;
        }
        if (outputData->mNumberBuffers >= 2 && outputData->mBuffers[1].mData == nullptr && scratchRight != nullptr) {
            outputData->mBuffers[1].mData = scratchRight;
            outputData->mBuffers[1].mDataByteSize = byteSize;
        }

        AudioUnitRenderActionFlags pullFlags = 0;
        const AUAudioUnitStatus status = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData);
        if (status != noErr) {
            return status;
        }

        BreezeDspEngineHandle dspHandle = (ctx && ctx->active.load(std::memory_order_acquire)) ? ctx->handle : nullptr;
        const bool inputIsSilence = (pullFlags & kAudioUnitRenderAction_OutputIsSilence) != 0;

        if (inputIsSilence) {
            if (dspHandle == nullptr || breeze_dsp_is_pure_bypass(dspHandle)) {
                if (actionFlags != nullptr) {
                    *actionFlags |= kAudioUnitRenderAction_OutputIsSilence;
                }
                return noErr;
            }
            // Zero output buffers explicitly before allowing active reverb/limiter tails to decay naturally.
            if (outputData->mNumberBuffers >= 1 && outputData->mBuffers[0].mData != nullptr) {
                const UInt32 clearBytes = std::min<UInt32>(byteSize, outputData->mBuffers[0].mDataByteSize);
                if (clearBytes > 0) {
                    std::memset(outputData->mBuffers[0].mData, 0, clearBytes);
                }
            }
            if (outputData->mNumberBuffers >= 2 && outputData->mBuffers[1].mData != nullptr) {
                const UInt32 clearBytes = std::min<UInt32>(byteSize, outputData->mBuffers[1].mDataByteSize);
                if (clearBytes > 0) {
                    std::memset(outputData->mBuffers[1].mData, 0, clearBytes);
                }
            }
        }

        if (dspHandle != nullptr) {
            if (outputData->mNumberBuffers >= 2) {
                float *left = static_cast<float *>(outputData->mBuffers[0].mData);
                float *right = static_cast<float *>(outputData->mBuffers[1].mData);
                if (left != nullptr || right != nullptr) {
                    breeze_dsp_process_noninterleaved_f32(dspHandle, left, right, frameCount);
                }
            } else if (outputData->mNumberBuffers == 1 && outputData->mBuffers[0].mNumberChannels == 1) {
                float *mono = static_cast<float *>(outputData->mBuffers[0].mData);
                if (mono != nullptr) {
                    breeze_dsp_process_noninterleaved_f32(dspHandle, mono, nullptr, frameCount);
                }
            }
        }

        return noErr;
    };
}

@end
