#ifndef BREEZE_DSP_CORE_H
#define BREEZE_DSP_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque handle to the 64-bit Pure LTI mastering DSP kernel.
typedef struct BreezeDspEngine BreezeDspEngine;
typedef BreezeDspEngine *BreezeDspEngineHandle;

/// Opaque handle to the 4-channel procedural ambient sound synthesizer.
typedef struct BreezeAmbientEngine BreezeAmbientEngine;
typedef BreezeAmbientEngine *BreezeAmbientEngineHandle;

/// Parametric EQ per-band filter topology identifiers (stored in BreezeDspParams.eqFilterType).
enum {
    BREEZE_PEQ_FILTER_PEAK = 0,
    BREEZE_PEQ_FILTER_LOW_SHELF = 1,
    BREEZE_PEQ_FILTER_HIGH_SHELF = 2,
    BREEZE_PEQ_FILTER_NOTCH = 3,
    BREEZE_PEQ_FILTER_BAND_PASS = 4
};

/// Stereo Schroeder reverb acoustic space presets (stored in BreezeDspParams.reverbMode).
enum {
    BREEZE_REVERB_NONE = 0,
    BREEZE_REVERB_SMALL_ROOM = 1,
    BREEZE_REVERB_CONCERT_HALL = 2,
    BREEZE_REVERB_LIVE_STAGE = 3,
    BREEZE_REVERB_CATHEDRAL = 4,
    BREEZE_REVERB_MEDIUM_ROOM = 5,
    BREEZE_REVERB_PLATE = 6
};

/// Lock-free tri-band telemetry snapshot consumed by 120Hz visualizers.
typedef struct BreezeDspRhythmTelemetry {
    float lowEnergy;
    float midEnergy;
    float highEnergy;
} BreezeDspRhythmTelemetry;

/// Full 64-bit Pure LTI mastering DSP parameter snapshot (plain C POD struct).
typedef struct BreezeDspParams {
    bool effectEnabled;

    /* 10-band Parametric Equalizer */
    float eqGainDb[10];         /* -10.0 .. +10.0 dB (safely clamped to -12 .. +12 dB) */
    float eqCenterHz[10];       /* 20.0 .. 20000.0 Hz */
    float eqQ[10];              /* 0.3 .. 8.0 */
    uint8_t eqFilterType[10];   /* 0=Peak, 1=LowShelf, 2=HighShelf, 3=Notch, 4=BandPass */

    /* Independent 2nd-order Butterworth boundary filters */
    int32_t highPassCutoffHz;   /* 0 = Off, 20..120 Hz (or up to Nyquist safety bound) */
    int32_t lowPassCutoffHz;    /* >= 20000 = Off, < 20000 Hz active */

    /* Preamp, balance, loudness, ReplayGain & ducking */
    float preampDb;             /* -12.0 .. +12.0 dB */
    int32_t loudnessGainMb;     /* 0 .. 1500 mB (Android parity: 0..15 dB * 0.45 soft enhancer) */
    float channelBalance;       /* -1.0 (Left) .. +1.0 (Right) */
    bool antiClipEnabled;       /* Stereo-linked envelope peak limiter + smart headroom */
    bool eqLoudnessEnabled;     /* Equal-loudness Fletcher-Munson contour */
    bool volumeNormalizationEnabled;
    float trackReplayGainDb;    /* Per-track ReplayGain offset in dB */
    float playbackDuckGain;     /* 0.1 .. 1.0 smooth ducking target gain */

    /* Pure LTI sub-bass & transient shaping (0 .. 100) */
    int32_t bassBoost;
    int32_t bassPunch;
    int32_t bassCutoffHz;       /* 40 .. 120 Hz */
    int32_t transientAttack;

    /* Pure LTI vocal clarity, de-esser, air exciter & analog warmth (0 .. 100) */
    int32_t vocalClarity;
    int32_t deEsser;
    int32_t airExciter;
    int32_t warmth;

    /* Spatial soundstage & 360-degree rotation (0 .. 100) */
    int32_t stereoWidth;
    int32_t stageDepth;
    int32_t crossfeed;
    int32_t rotationSpeed;

    /* Stereo Schroeder reverb */
    uint8_t reverbMode;         /* 0=None, 1=SmallRoom, 2=ConcertHall, 3=LiveStage, 4=Cathedral */
    int32_t reverbWet;          /* 0 .. 100 */
    int32_t reverbPreDelayMs;   /* 0 .. 80 ms */
    int32_t reverbDamp;         /* 0 .. 100 */

    /* 513-bin UPOLS Partitioned FFT Stereo Convolution (Official .irs / .wav) */
    bool convolverEnabled;      /* Enables loaded impulse response convolution when IR is ready */
    int32_t irsWetMix;          /* 0 .. 1000 permille (default 850 = 85% wet / 15% dry) */

    /* 64-bit Car cabin acoustic overlay */
    bool carCabinActive;
    float carLeftItdDelayMs;        /* e.g. 2.25 ms Driver Sweet Spot */
    float carRightDistanceTrimDb;   /* e.g. 1.40 dB */
    float carStageLiftDb;           /* e.g. 2.60 dB */
    float carRoadNoiseSubBoostDb;   /* e.g. 3.20 dB */
    float carDoorAntiBoomCutDb;     /* e.g. -2.00 dB */
    float carStereoWidthBoost;      /* 0.0 .. 0.50 */
    bool carNavSpectralDuckActive;  /* 1.85 kHz navigation vocal spectral ducking */
} BreezeDspParams;

/// Parameters for the 4-channel procedural ambient sound synthesizer.
typedef struct BreezeAmbientParams {
    bool masterEnabled;
    float rainLevel;            /* 0.0 .. 1.0 */
    float vinylLevel;           /* 0.0 .. 1.0 */
    float campfireLevel;        /* 0.0 .. 1.0 */
    float oceanLevel;           /* 0.0 .. 1.0 */
    float duckScale;            /* 0.0 .. 1.0 */
} BreezeAmbientParams;

/* ========================================================================= */
/* Mastering DSP Engine API                                                  */
/* ========================================================================= */

/// Returns the ABI version of the BreezeDspCore C++17 static kernel.
uint32_t breeze_dsp_abi_version(void);

/// Returns a neutral pure-bypass default BreezeDspParams snapshot.
BreezeDspParams breeze_dsp_params_default(void);

/// Allocates a new DSP engine instance. Must be called outside the real-time audio thread.
BreezeDspEngineHandle breeze_dsp_create(double sampleRate);

/// Destroys a DSP engine instance. Must be called outside the real-time audio thread.
void breeze_dsp_destroy(BreezeDspEngineHandle handle);

/// Reconfigures the engine sample rate and resets internal filter states.
/// Must be called outside the real-time render callback (e.g. allocateRenderResources).
void breeze_dsp_configure(BreezeDspEngineHandle handle, double sampleRate);

/// Resets internal filter delay lines without releasing allocated memory.
/// Safe to invoke when playback seeks or resets.
void breeze_dsp_reset(BreezeDspEngineHandle handle);

/// Lock-free bypass toggle safe to call from any thread.
void breeze_dsp_set_bypass(BreezeDspEngineHandle handle, bool bypass);

/// Lock-free bypass query safe to call from any thread.
bool breeze_dsp_is_bypassed(BreezeDspEngineHandle handle);

/// Lock-free atomic submission of the complete DSP parameter snapshot from any control thread.
void breeze_dsp_update_params(BreezeDspEngineHandle handle, const BreezeDspParams *params);

/// Lock-free query indicating whether the engine is currently in zero-modification pure bypass.
bool breeze_dsp_is_pure_bypass(BreezeDspEngineHandle handle);

/// Lock-free telemetry switch (disable during background/off-screen playback to save CPU).
void breeze_dsp_set_telemetry_enabled(BreezeDspEngineHandle handle, bool enabled);

/// Lock-free telemetry query safe to call from any thread.
bool breeze_dsp_is_telemetry_enabled(BreezeDspEngineHandle handle);

/// Lock-free read of the latest tri-band energy snapshot.
BreezeDspRhythmTelemetry breeze_dsp_read_telemetry(BreezeDspEngineHandle handle);

/// Batch analytical magnitude response (dB) of the 10-band PEQ + HPF/LPF cascade for UI plotting.
void breeze_dsp_compute_peq_response_db(
    const BreezeDspParams *params,
    double sampleRate,
    const float *freqsHz,
    float *outMagDb,
    uint32_t count
);

/// Real-time audio thread entry point for non-interleaved stereo/mono Float32 buffers.
/// Real-time guarantee: zero heap allocations, zero locks, zero Objective-C/Swift calls.
void breeze_dsp_process_noninterleaved_f32(
    BreezeDspEngineHandle handle,
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
);

/* ========================================================================= */
/* 513-bin UPOLS Stereo Convolution, Anti-Pop Fade & Equal-Power Crossfade   */
/* ========================================================================= */

/// Returns the sample-rate adaptive max partition budget for the 513-bin UPOLS convolver.
uint32_t breeze_dsp_convolver_max_partitions_for_rate(double sampleRate);

/// Precomputes and lock-free publishes a stereo/mono impulse response (.irs/.wav) for convolution.
/// Must be called outside the real-time audio thread. Passing NULL or tapCount == 0 clears the IR.
bool breeze_dsp_set_impulse_response(
    BreezeDspEngineHandle handle,
    const float *leftTaps,
    const float *rightTaps,
    uint32_t tapCount,
    double irSampleRateHz
);

/// Clears the active impulse response without blocking the audio thread.
void breeze_dsp_clear_impulse_response(BreezeDspEngineHandle handle);

/// Lock-free query indicating whether a valid impulse response is loaded.
bool breeze_dsp_has_impulse_response(BreezeDspEngineHandle handle);

/// Requests a sample-accurate raised-cosine anti-pop fade-in (clamped to 20..160 ms) on the audio thread.
void breeze_dsp_request_anti_pop_fade_in(BreezeDspEngineHandle handle, int32_t durationMs);

/// Arms a sample-accurate 64-bit equal-power crossfade envelope (fadeIn=true: sin, fadeIn=false: cos) on the audio thread.
void breeze_dsp_arm_crossfade_gain(BreezeDspEngineHandle handle, bool fadeIn, int32_t durationMs);

/// Immediately clears any active crossfade envelope back to unity gain on the audio thread.
void breeze_dsp_clear_crossfade_gain(BreezeDspEngineHandle handle);

/* ========================================================================= */
/* 4-Channel Procedural Ambient Sound Synthesizer API                        */
/* ========================================================================= */

/// Returns a muted default BreezeAmbientParams snapshot (duckScale = 1.0).
BreezeAmbientParams breeze_ambient_params_default(void);

/// Allocates a new ambient synthesizer instance. Call outside the real-time audio thread.
BreezeAmbientEngineHandle breeze_ambient_create(double sampleRate);

/// Destroys an ambient synthesizer instance. Call outside the real-time audio thread.
void breeze_ambient_destroy(BreezeAmbientEngineHandle handle);

/// Reconfigures synthesizer sample rate and resets internal states.
void breeze_ambient_configure(BreezeAmbientEngineHandle handle, double sampleRate);

/// Resets synthesizer filter states and ramp envelopes without freeing memory.
void breeze_ambient_reset(BreezeAmbientEngineHandle handle);

/// Lock-free atomic parameter update from any control thread.
void breeze_ambient_update_params(BreezeAmbientEngineHandle handle, const BreezeAmbientParams *params);

/// Real-time mono Float32 rendering (zero allocations, zero locks).
void breeze_ambient_process_mono_f32(
    BreezeAmbientEngineHandle handle,
    float *outputChannel,
    uint32_t frameCount
);

/// Real-time stereo non-interleaved Float32 rendering (zero allocations, zero locks).
void breeze_ambient_process_stereo_f32(
    BreezeAmbientEngineHandle handle,
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
);

#ifdef __cplusplus
}
#endif

#endif /* BREEZE_DSP_CORE_H */
