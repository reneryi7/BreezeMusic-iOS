#import "BreezeCrossfadeGainAUAudioUnit.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <vector>

namespace {

constexpr OSType kBreezeCrossfadeSubType = 'bzx1';
constexpr OSType kBreezeCrossfadeManufacturer = 'BrzM';
constexpr UInt32 kBreezeCrossfadeVersion = 0x00020000;
constexpr double kHalfPi = 1.57079632679489661923;
constexpr double kPi = 3.14159265358979323846;

enum class DeckEnvelopeCmd : uint32_t {
    None = 0U,
    ResetUnity = 1U,
    HeldZero = 2U,
    FadeInEqualPower = 3U,
    FadeOutEqualPower = 4U,
    SmoothRestoreUnity = 5U
};

enum class DeckEnvelopeModeRT : uint32_t {
    Unity = 0U,
    FadeInEqualPower = 1U,
    FadeOutEqualPower = 2U,
    HeldZero = 3U,
    SmoothRestoreUnity = 4U
};

struct CrossfadeGainRenderContext {
    std::atomic<bool> active{true};
    std::atomic<double> sampleRate{48000.0};
    std::atomic<AUAudioFrameCount> allocatedMaxFrames{4096};

    // Packed command: bits [63..35]=seq (29 bits), bits [34..32]=cmd (3 bits), bits [31..0]=durationMs
    std::atomic<uint64_t> pendingCommand{0ULL};
    std::atomic<uint32_t> observedMode{0U};
    std::atomic<float> observedGain{1.0f};

    // Audio-thread exclusively owned state (zero locks, zero allocs)
    uint64_t lastConsumedSeq = 0ULL;
    DeckEnvelopeModeRT modeRT = DeckEnvelopeModeRT::Unity;
    double startGainRT = 1.0;
    double currentGainRT = 1.0;
    uint32_t frameCursorRT = 0U;
    uint32_t totalFramesRT = 0U;

    std::vector<float> scratchLeft;
    std::vector<float> scratchRight;

    explicit CrossfadeGainRenderContext(double initialSampleRate, AUAudioFrameCount initialMaxFrames = 4096)
        : sampleRate(initialSampleRate),
          allocatedMaxFrames(initialMaxFrames),
          scratchLeft(initialMaxFrames, 0.0f),
          scratchRight(initialMaxFrames, 0.0f) {}

    void enqueueCommand(DeckEnvelopeCmd cmd, uint32_t durationMs) noexcept {
        const uint64_t cmdBits = static_cast<uint64_t>(cmd) & 0x7ULL;
        uint64_t prev = pendingCommand.load(std::memory_order_relaxed);
        uint64_t next = 0ULL;
        do {
            const uint64_t nextSeq = ((prev >> 35U) + 1ULL) & 0x1FFFFFFFULL;
            const uint64_t safeSeq = (nextSeq == 0ULL) ? 1ULL : nextSeq;
            next = (safeSeq << 35U) | (cmdBits << 32U) | static_cast<uint64_t>(durationMs);
        } while (!pendingCommand.compare_exchange_weak(
            prev, next, std::memory_order_release, std::memory_order_relaxed
        ));
    }

    void consumePendingCommandRT(double sr) noexcept {
        const uint64_t raw = pendingCommand.load(std::memory_order_acquire);
        const uint64_t seq = raw >> 35U;
        if (seq == 0ULL || seq == lastConsumedSeq) {
            return;
        }
        lastConsumedSeq = seq;
        const auto cmd = static_cast<DeckEnvelopeCmd>((raw >> 32U) & 0x7ULL);
        const uint32_t durationMs = static_cast<uint32_t>(raw & 0xFFFFFFFFULL);
        const double safeSr = (std::isfinite(sr) && sr >= 8000.0 && sr <= 384000.0) ? sr : 48000.0;

        switch (cmd) {
            case DeckEnvelopeCmd::ResetUnity:
                modeRT = DeckEnvelopeModeRT::Unity;
                startGainRT = 1.0;
                currentGainRT = 1.0;
                frameCursorRT = 0U;
                totalFramesRT = 0U;
                break;

            case DeckEnvelopeCmd::HeldZero:
                modeRT = DeckEnvelopeModeRT::HeldZero;
                startGainRT = 0.0;
                currentGainRT = 0.0;
                frameCursorRT = 0U;
                totalFramesRT = 0U;
                break;

            case DeckEnvelopeCmd::FadeInEqualPower:
                modeRT = DeckEnvelopeModeRT::FadeInEqualPower;
                startGainRT = 0.0;
                currentGainRT = 0.0;
                frameCursorRT = 0U;
                totalFramesRT = std::max<uint32_t>(
                    16U, static_cast<uint32_t>((safeSr * static_cast<double>(durationMs)) / 1000.0)
                );
                break;

            case DeckEnvelopeCmd::FadeOutEqualPower:
                modeRT = DeckEnvelopeModeRT::FadeOutEqualPower;
                startGainRT = std::clamp(currentGainRT, 0.0, 1.0);
                frameCursorRT = 0U;
                totalFramesRT = std::max<uint32_t>(
                    16U, static_cast<uint32_t>((safeSr * static_cast<double>(durationMs)) / 1000.0)
                );
                break;

            case DeckEnvelopeCmd::SmoothRestoreUnity:
                if (currentGainRT >= 0.9999) {
                    modeRT = DeckEnvelopeModeRT::Unity;
                    currentGainRT = 1.0;
                    frameCursorRT = 0U;
                    totalFramesRT = 0U;
                } else {
                    modeRT = DeckEnvelopeModeRT::SmoothRestoreUnity;
                    startGainRT = std::clamp(currentGainRT, 0.0, 1.0);
                    frameCursorRT = 0U;
                    totalFramesRT = std::max<uint32_t>(
                        16U, static_cast<uint32_t>((safeSr * static_cast<double>(durationMs)) / 1000.0)
                    );
                }
                break;

            case DeckEnvelopeCmd::None:
                break;
        }
        observedMode.store(static_cast<uint32_t>(modeRT), std::memory_order_relaxed);
        observedGain.store(static_cast<float>(currentGainRT), std::memory_order_relaxed);
    }

    void processRT(float *left, float *right, uint32_t frameCount) noexcept {
        if (modeRT == DeckEnvelopeModeRT::Unity || frameCount == 0U) {
            return;
        }
        if (modeRT == DeckEnvelopeModeRT::HeldZero) {
            if (left != nullptr) {
                std::memset(left, 0, frameCount * sizeof(float));
            }
            if (right != nullptr) {
                std::memset(right, 0, frameCount * sizeof(float));
            }
            currentGainRT = 0.0;
            observedGain.store(0.0f, std::memory_order_relaxed);
            return;
        }

        double g = currentGainRT;
        for (uint32_t i = 0U; i < frameCount; ++i) {
            if (modeRT == DeckEnvelopeModeRT::FadeInEqualPower) {
                if (frameCursorRT >= totalFramesRT) {
                    g = 1.0;
                    modeRT = DeckEnvelopeModeRT::Unity;
                } else {
                    const double t = static_cast<double>(frameCursorRT) / static_cast<double>(totalFramesRT);
                    g = std::sin(t * kHalfPi);
                    ++frameCursorRT;
                }
            } else if (modeRT == DeckEnvelopeModeRT::FadeOutEqualPower) {
                if (frameCursorRT >= totalFramesRT) {
                    g = 0.0;
                    modeRT = DeckEnvelopeModeRT::HeldZero;
                } else {
                    const double t = static_cast<double>(frameCursorRT) / static_cast<double>(totalFramesRT);
                    g = startGainRT * std::cos(t * kHalfPi);
                    ++frameCursorRT;
                }
            } else if (modeRT == DeckEnvelopeModeRT::SmoothRestoreUnity) {
                if (frameCursorRT >= totalFramesRT) {
                    g = 1.0;
                    modeRT = DeckEnvelopeModeRT::Unity;
                } else {
                    const double t = static_cast<double>(frameCursorRT) / static_cast<double>(totalFramesRT);
                    const double blend = 0.5 * (1.0 - std::cos(kPi * t));
                    g = startGainRT + (1.0 - startGainRT) * blend;
                    ++frameCursorRT;
                }
            } else if (modeRT == DeckEnvelopeModeRT::HeldZero) {
                g = 0.0;
            } else {
                g = 1.0;
            }

            if (left != nullptr) {
                const double sL = static_cast<double>(left[i]) * g;
                left[i] = std::isfinite(sL) ? static_cast<float>(sL) : 0.0f;
            }
            if (right != nullptr) {
                const double sR = static_cast<double>(right[i]) * g;
                right[i] = std::isfinite(sR) ? static_cast<float>(sR) : 0.0f;
            }
        }

        currentGainRT = g;
        observedMode.store(static_cast<uint32_t>(modeRT), std::memory_order_relaxed);
        observedGain.store(static_cast<float>(g), std::memory_order_relaxed);
    }
};

} // namespace

@implementation BreezeCrossfadeGainAUAudioUnit {
    AUAudioUnitBus *_inputBus;
    AUAudioUnitBus *_outputBus;
    AUAudioUnitBusArray *_inputBusArray;
    AUAudioUnitBusArray *_outputBusArray;

    std::shared_ptr<CrossfadeGainRenderContext> _context;
}

+ (AudioComponentDescription)componentDescription {
    AudioComponentDescription desc = {0};
    desc.componentType = kAudioUnitType_Effect;
    desc.componentSubType = kBreezeCrossfadeSubType;
    desc.componentManufacturer = kBreezeCrossfadeManufacturer;
    desc.componentFlags = 0;
    desc.componentFlagsMask = 0;
    return desc;
}

+ (void)registerAudioUnitComponent {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [AUAudioUnit registerSubclass:self
               asComponentDescription:[self componentDescription]
                                 name:@"BreezeMusic: Sample-Accurate Crossfade Gain"
                              version:kBreezeCrossfadeVersion];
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

    _context = std::make_shared<CrossfadeGainRenderContext>(defaultFormat.sampleRate, 4096);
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

- (BOOL)isEnvelopeActive {
    if (!_context) {
        return NO;
    }
    return _context->observedMode.load(std::memory_order_relaxed) != static_cast<uint32_t>(DeckEnvelopeModeRT::Unity);
}

- (float)currentLinearGain {
    if (!_context) {
        return 1.0f;
    }
    return _context->observedGain.load(std::memory_order_relaxed);
}

- (void)armEqualPowerFadeInMs:(int32_t)durationMs {
    if (_context) {
        const uint32_t clamped = static_cast<uint32_t>(std::clamp<int32_t>(durationMs, 50, 15000));
        _context->enqueueCommand(DeckEnvelopeCmd::FadeInEqualPower, clamped);
    }
}

- (void)armEqualPowerFadeOutMs:(int32_t)durationMs {
    if (_context) {
        const uint32_t clamped = static_cast<uint32_t>(std::clamp<int32_t>(durationMs, 50, 15000));
        _context->enqueueCommand(DeckEnvelopeCmd::FadeOutEqualPower, clamped);
    }
}

- (void)armSmoothRestoreToUnityMs:(int32_t)durationMs {
    if (_context) {
        const uint32_t clamped = static_cast<uint32_t>(std::clamp<int32_t>(durationMs, 12, 500));
        _context->enqueueCommand(DeckEnvelopeCmd::SmoothRestoreUnity, clamped);
    }
}

- (void)setHeldZero {
    if (_context) {
        _context->enqueueCommand(DeckEnvelopeCmd::HeldZero, 0U);
    }
}

- (void)resetToUnity {
    if (_context) {
        _context->enqueueCommand(DeckEnvelopeCmd::ResetUnity, 0U);
    }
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
        _context->sampleRate.store(_outputBus.format.sampleRate, std::memory_order_release);
    }
    return YES;
}

- (void)deallocateRenderResources {
    [super deallocateRenderResources];
    if (_context) {
        std::fill(_context->scratchLeft.begin(), _context->scratchLeft.end(), 0.0f);
        std::fill(_context->scratchRight.begin(), _context->scratchRight.end(), 0.0f);
    }
}

- (AUInternalRenderBlock)internalRenderBlock {
    std::shared_ptr<CrossfadeGainRenderContext> ctx = _context;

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

        if (!ctx || !ctx->active.load(std::memory_order_acquire)) {
            return noErr;
        }

        const double sr = ctx->sampleRate.load(std::memory_order_acquire);
        ctx->consumePendingCommandRT(sr);

        const bool inputIsSilence = (pullFlags & kAudioUnitRenderAction_OutputIsSilence) != 0;
        if (ctx->modeRT == DeckEnvelopeModeRT::HeldZero) {
            if (outputData->mNumberBuffers >= 1 && outputData->mBuffers[0].mData != nullptr) {
                std::memset(outputData->mBuffers[0].mData, 0, std::min<UInt32>(byteSize, outputData->mBuffers[0].mDataByteSize));
            }
            if (outputData->mNumberBuffers >= 2 && outputData->mBuffers[1].mData != nullptr) {
                std::memset(outputData->mBuffers[1].mData, 0, std::min<UInt32>(byteSize, outputData->mBuffers[1].mDataByteSize));
            }
            if (actionFlags != nullptr) {
                *actionFlags |= kAudioUnitRenderAction_OutputIsSilence;
            }
            return noErr;
        }

        if (inputIsSilence) {
            // Advance envelope cursor even during silent input blocks so fade duration stays wall-clock accurate
            if (ctx->modeRT != DeckEnvelopeModeRT::Unity) {
                ctx->processRT(nullptr, nullptr, frameCount);
            }
            if (actionFlags != nullptr) {
                *actionFlags |= kAudioUnitRenderAction_OutputIsSilence;
            }
            return noErr;
        }

        if (ctx->modeRT == DeckEnvelopeModeRT::Unity) {
            return noErr;
        }

        if (outputData->mNumberBuffers >= 2) {
            float *left = static_cast<float *>(outputData->mBuffers[0].mData);
            float *right = static_cast<float *>(outputData->mBuffers[1].mData);
            ctx->processRT(left, right, frameCount);
        } else if (outputData->mNumberBuffers == 1 && outputData->mBuffers[0].mNumberChannels == 1) {
            float *mono = static_cast<float *>(outputData->mBuffers[0].mData);
            ctx->processRT(mono, nullptr, frameCount);
        }

        return noErr;
    };
}

@end
