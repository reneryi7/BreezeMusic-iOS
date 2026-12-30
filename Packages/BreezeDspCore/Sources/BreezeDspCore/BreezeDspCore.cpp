#include "BreezeDspCore.h"

#include "AmbientSynthesizer.hpp"
#include "MasteringDspEngine.hpp"

#include <new>

namespace {
constexpr uint32_t kBreezeDspAbiVersion = 1U;
}

extern "C" {

/* ========================================================================= */
/* Mastering DSP Engine C ABI                                                */
/* ========================================================================= */

uint32_t breeze_dsp_abi_version(void) {
    return kBreezeDspAbiVersion;
}

BreezeDspParams breeze_dsp_params_default(void) {
    return breeze::dsp::makeDefaultDspParams();
}

BreezeDspEngineHandle breeze_dsp_create(double sampleRate) {
    return new (std::nothrow) BreezeDspEngine(sampleRate);
}

void breeze_dsp_destroy(BreezeDspEngineHandle handle) {
    delete handle;
}

void breeze_dsp_configure(BreezeDspEngineHandle handle, double sampleRate) {
    if (handle == nullptr) {
        return;
    }
    handle->configure(sampleRate);
}

void breeze_dsp_reset(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return;
    }
    handle->reset();
}

void breeze_dsp_set_bypass(BreezeDspEngineHandle handle, bool bypass) {
    if (handle == nullptr) {
        return;
    }
    handle->setBypass(bypass);
}

bool breeze_dsp_is_bypassed(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return true;
    }
    return handle->isBypassed();
}

void breeze_dsp_update_params(BreezeDspEngineHandle handle, const BreezeDspParams *params) {
    if (handle == nullptr || params == nullptr) {
        return;
    }
    handle->updateParams(*params);
}

bool breeze_dsp_is_pure_bypass(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return true;
    }
    return handle->isPureBypass();
}

void breeze_dsp_set_telemetry_enabled(BreezeDspEngineHandle handle, bool enabled) {
    if (handle == nullptr) {
        return;
    }
    handle->setTelemetryEnabled(enabled);
}

bool breeze_dsp_is_telemetry_enabled(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return false;
    }
    return handle->isTelemetryEnabled();
}

BreezeDspRhythmTelemetry breeze_dsp_read_telemetry(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return BreezeDspRhythmTelemetry{0.0f, 0.0f, 0.0f};
    }
    return handle->readTelemetry();
}

void breeze_dsp_compute_peq_response_db(
    const BreezeDspParams *params,
    double sampleRate,
    const float *freqsHz,
    float *outMagDb,
    uint32_t count
) {
    breeze::dsp::computePeqResponseDb(params, sampleRate, freqsHz, outMagDb, count);
}

void breeze_dsp_process_noninterleaved_f32(
    BreezeDspEngineHandle handle,
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
) {
    if (handle == nullptr || frameCount == 0U) {
        return;
    }
    handle->processNonInterleavedF32(leftChannel, rightChannel, frameCount);
}

uint32_t breeze_dsp_convolver_max_partitions_for_rate(double sampleRate) {
    return breeze::dsp::PartitionedFftConvolver::maxPartitionsForSampleRate(sampleRate);
}

bool breeze_dsp_set_impulse_response(
    BreezeDspEngineHandle handle,
    const float *leftTaps,
    const float *rightTaps,
    uint32_t tapCount,
    double irSampleRateHz
) {
    if (handle == nullptr) {
        return false;
    }
    return handle->setImpulseResponse(leftTaps, rightTaps, tapCount, irSampleRateHz);
}

void breeze_dsp_clear_impulse_response(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return;
    }
    handle->clearImpulseResponse();
}

bool breeze_dsp_has_impulse_response(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return false;
    }
    return handle->hasImpulseResponse();
}

void breeze_dsp_request_anti_pop_fade_in(BreezeDspEngineHandle handle, int32_t durationMs) {
    if (handle == nullptr) {
        return;
    }
    handle->requestAntiPopFadeIn(durationMs);
}

void breeze_dsp_arm_crossfade_gain(BreezeDspEngineHandle handle, bool fadeIn, int32_t durationMs) {
    if (handle == nullptr) {
        return;
    }
    handle->armCrossfadeGain(fadeIn, durationMs);
}

void breeze_dsp_clear_crossfade_gain(BreezeDspEngineHandle handle) {
    if (handle == nullptr) {
        return;
    }
    handle->clearCrossfadeGain();
}

/* ========================================================================= */
/* 4-Channel Procedural Ambient Sound Synthesizer C ABI                      */
/* ========================================================================= */

BreezeAmbientParams breeze_ambient_params_default(void) {
    return breeze::dsp::makeDefaultAmbientParams();
}

BreezeAmbientEngineHandle breeze_ambient_create(double sampleRate) {
    return new (std::nothrow) BreezeAmbientEngine(sampleRate);
}

void breeze_ambient_destroy(BreezeAmbientEngineHandle handle) {
    delete handle;
}

void breeze_ambient_configure(BreezeAmbientEngineHandle handle, double sampleRate) {
    if (handle == nullptr) {
        return;
    }
    handle->configure(sampleRate);
}

void breeze_ambient_reset(BreezeAmbientEngineHandle handle) {
    if (handle == nullptr) {
        return;
    }
    handle->reset();
}

void breeze_ambient_update_params(BreezeAmbientEngineHandle handle, const BreezeAmbientParams *params) {
    if (handle == nullptr || params == nullptr) {
        return;
    }
    handle->updateParams(*params);
}

void breeze_ambient_process_mono_f32(
    BreezeAmbientEngineHandle handle,
    float *outputChannel,
    uint32_t frameCount
) {
    if (handle == nullptr || frameCount == 0U) {
        return;
    }
    handle->processMonoF32(outputChannel, frameCount);
}

void breeze_ambient_process_stereo_f32(
    BreezeAmbientEngineHandle handle,
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
) {
    if (handle == nullptr || frameCount == 0U) {
        return;
    }
    handle->processStereoF32(leftChannel, rightChannel, frameCount);
}

} // extern "C"
