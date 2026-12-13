#import "BreezeAmbientBridge.h"

#include <atomic>
#include <cstring>
#include <memory>

namespace {

struct AmbientRenderContext {
    BreezeAmbientEngineHandle handle = nullptr;
    std::atomic<bool> active{true};
    std::atomic<double> configuredSampleRate{48000.0};

    explicit AmbientRenderContext(double initialSampleRate) noexcept
        : handle(breeze_ambient_create(initialSampleRate)),
          active(true),
          configuredSampleRate(initialSampleRate) {}

    ~AmbientRenderContext() noexcept {
        active.store(false, std::memory_order_release);
        if (handle != nullptr) {
            breeze_ambient_destroy(handle);
            handle = nullptr;
        }
    }

    AmbientRenderContext(const AmbientRenderContext &) = delete;
    AmbientRenderContext &operator=(const AmbientRenderContext &) = delete;
};

} // namespace

@implementation BreezeAmbientSynthHost {
    std::shared_ptr<AmbientRenderContext> _context;
}

- (instancetype)initWithSampleRate:(double)sampleRate {
    self = [super init];
    if (!self) {
        return nil;
    }
    const double safeRate = (sampleRate > 0.0) ? sampleRate : 48000.0;
    _context = std::make_shared<AmbientRenderContext>(safeRate);
    return self;
}

- (void)dealloc {
    if (_context) {
        _context->active.store(false, std::memory_order_release);
    }
}

- (double)configuredSampleRate {
    return _context ? _context->configuredSampleRate.load(std::memory_order_acquire) : 48000.0;
}

- (void)configureSampleRate:(double)sampleRate {
    if (!_context || _context->handle == nullptr || sampleRate <= 0.0) {
        return;
    }
    _context->configuredSampleRate.store(sampleRate, std::memory_order_release);
    breeze_ambient_configure(_context->handle, sampleRate);
}

- (void)reset {
    if (_context && _context->handle != nullptr) {
        breeze_ambient_reset(_context->handle);
    }
}

- (void)updateParams:(BreezeAmbientParams)params {
    if (_context && _context->handle != nullptr) {
        breeze_ambient_update_params(_context->handle, &params);
    }
}

- (void)invalidate {
    if (_context) {
        _context->active.store(false, std::memory_order_release);
    }
}

- (AVAudioSourceNodeRenderBlock)makeRealtimeRenderBlock {
    std::shared_ptr<AmbientRenderContext> ctx = _context;

    return ^OSStatus(
        BOOL *isSilence,
        const AudioTimeStamp *timestamp,
        AVAudioFrameCount frameCount,
        AudioBufferList *outputData
    ) {
        (void)timestamp;

        if (outputData == nullptr || frameCount == 0) {
            if (isSilence != nullptr) {
                *isSilence = YES;
            }
            return noErr;
        }

        BreezeAmbientEngineHandle handle = (ctx && ctx->active.load(std::memory_order_acquire)) ? ctx->handle : nullptr;
        if (handle == nullptr) {
            for (UInt32 i = 0; i < outputData->mNumberBuffers; ++i) {
                if (outputData->mBuffers[i].mData != nullptr && outputData->mBuffers[i].mDataByteSize > 0) {
                    std::memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
                }
            }
            if (isSilence != nullptr) {
                *isSilence = YES;
            }
            return noErr;
        }

        if (outputData->mNumberBuffers >= 2) {
            float *left = static_cast<float *>(outputData->mBuffers[0].mData);
            float *right = static_cast<float *>(outputData->mBuffers[1].mData);
            if (left != nullptr || right != nullptr) {
                breeze_ambient_process_stereo_f32(handle, left, right, frameCount);
            }
        } else if (outputData->mNumberBuffers == 1 && outputData->mBuffers[0].mNumberChannels == 1) {
            float *mono = static_cast<float *>(outputData->mBuffers[0].mData);
            if (mono != nullptr) {
                breeze_ambient_process_mono_f32(handle, mono, frameCount);
            }
        } else {
            for (UInt32 i = 0; i < outputData->mNumberBuffers; ++i) {
                if (outputData->mBuffers[i].mData != nullptr && outputData->mBuffers[i].mDataByteSize > 0) {
                    std::memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
                }
            }
            if (isSilence != nullptr) {
                *isSilence = YES;
            }
        }

        return noErr;
    };
}

- (AVAudioSourceNode *)makeSourceNodeWithFormat:(AVAudioFormat *)format {
    if (format.sampleRate > 0.0 && format.sampleRate != self.configuredSampleRate) {
        [self configureSampleRate:format.sampleRate];
    }
    return [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:[self makeRealtimeRenderBlock]];
}

@end
