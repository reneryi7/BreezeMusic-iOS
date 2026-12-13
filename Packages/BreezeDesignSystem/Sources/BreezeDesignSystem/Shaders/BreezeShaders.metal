#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// ============================================================================
// BreezeMusic-iOS Native Metal Shader Suite (iOS 17.0+, Metal 3.0+)
// Zero-allocation GPU perceptual OKLab blending, irrational-frequency infinite
// evolution (zero loop reset), procedural stardust, 4-layer prism rim, & glass.
// ============================================================================

constant float BREEZE_PI = 3.14159265359f;
constant float BREEZE_TAU = 6.28318530718f;
constant float BREEZE_PHI = 1.61803398875f;
constant float BREEZE_SQRT2 = 1.41421356237f;
constant float BREEZE_SQRT3 = 1.73205080757f;

// MARK: - Perceptual OKLab Color Math (Björn Ottosson Official Matrices)

static inline float breezeSq(float x) {
    return x * x;
}

static inline float breezeSrgbChannelToLinear(float c) {
    float x = clamp(c, 0.0f, 1.0f);
    return (x <= 0.04045f) ? (x / 12.92f) : pow((x + 0.055f) / 1.055f, 2.4f);
}

static inline float breezeLinearChannelToSrgb(float v) {
    float x = clamp(v, 0.0f, 1.0f);
    return (x <= 0.0031308f) ? (12.92f * x) : (1.055f * pow(x, 1.0f / 2.4f) - 0.055f);
}

static inline float3 breezeSrgbToLinear(float3 rgb) {
    return float3(
        breezeSrgbChannelToLinear(rgb.r),
        breezeSrgbChannelToLinear(rgb.g),
        breezeSrgbChannelToLinear(rgb.b)
    );
}

static inline float3 breezeLinearToSrgb(float3 lin) {
    return float3(
        breezeLinearChannelToSrgb(lin.r),
        breezeLinearChannelToSrgb(lin.g),
        breezeLinearChannelToSrgb(lin.b)
    );
}

static inline float3 breezeSrgbToOklab(float3 srgb) {
    float3 lin = breezeSrgbToLinear(srgb);
    float lCone = max(0.4122214708f * lin.r + 0.5363325363f * lin.g + 0.0514459929f * lin.b, 0.0f);
    float mCone = max(0.2119034982f * lin.r + 0.6806995451f * lin.g + 0.1073969566f * lin.b, 0.0f);
    float sCone = max(0.0883024619f * lin.r + 0.2817188376f * lin.g + 0.6299787005f * lin.b, 0.0f);

    float lp = (lCone > 1e-7f) ? pow(lCone, 0.33333334f) : 0.0f;
    float mp = (mCone > 1e-7f) ? pow(mCone, 0.33333334f) : 0.0f;
    float sp = (sCone > 1e-7f) ? pow(sCone, 0.33333334f) : 0.0f;

    return float3(
        0.2104542553f * lp + 0.7936177850f * mp - 0.0040720468f * sp,
        1.9779984951f * lp - 2.4285922050f * mp + 0.4505937099f * sp,
        0.0259040371f * lp + 0.7827717662f * mp - 0.8086757660f * sp
    );
}

static inline float3 breezeOklabToSrgb(float3 lab) {
    float lp = lab.x + 0.3963377774f * lab.y + 0.2158037573f * lab.z;
    float mp = lab.x - 0.1055613458f * lab.y - 0.0638541728f * lab.z;
    float sp = lab.x - 0.0894841775f * lab.y - 1.2914855480f * lab.z;

    float lc = lp * lp * lp;
    float mc = mp * mp * mp;
    float sc = sp * sp * sp;

    float3 lin = float3(
         4.0767416621f * lc - 3.3077115913f * mc + 0.2309699292f * sc,
        -1.2684380046f * lc + 2.6097574011f * mc - 0.3413193965f * sc,
        -0.0041960863f * lc - 0.7034186147f * mc + 1.7076147010f * sc
    );

    // Luminance-preserving soft gamut pullback prevents hue shift on saturated midpoints
    if (lin.r < 0.0f || lin.g < 0.0f || lin.b < 0.0f || lin.r > 1.0f || lin.g > 1.0f || lin.b > 1.0f) {
        float y = clamp(0.2126f * lin.r + 0.7152f * lin.g + 0.0722f * lin.b, 0.0f, 1.0f);
        float scale = 1.0f;
        if (lin.r < 0.0f) { scale = (y > 1e-6f) ? min(scale, y / (y - lin.r)) : 0.0f; }
        if (lin.g < 0.0f) { scale = (y > 1e-6f) ? min(scale, y / (y - lin.g)) : 0.0f; }
        if (lin.b < 0.0f) { scale = (y > 1e-6f) ? min(scale, y / (y - lin.b)) : 0.0f; }
        if (lin.r > 1.0f) { scale = (y < 1.0f - 1e-6f) ? min(scale, (1.0f - y) / (lin.r - y)) : 0.0f; }
        if (lin.g > 1.0f) { scale = (y < 1.0f - 1e-6f) ? min(scale, (1.0f - y) / (lin.g - y)) : 0.0f; }
        if (lin.b > 1.0f) { scale = (y < 1.0f - 1e-6f) ? min(scale, (1.0f - y) / (lin.b - y)) : 0.0f; }
        scale = clamp(scale, 0.0f, 1.0f);
        lin = clamp(float3(y) + (lin - float3(y)) * scale, 0.0f, 1.0f);
    }

    return breezeLinearToSrgb(lin);
}

static inline float3 breezeLerpOklab(float3 fromSrgb, float3 toSrgb, float t) {
    float u = clamp(t, 0.0f, 1.0f);
    if (u <= 0.0005f) { return fromSrgb; }
    if (u >= 0.9995f) { return toSrgb; }
    float3 labA = breezeSrgbToOklab(fromSrgb);
    float3 labB = breezeSrgbToOklab(toSrgb);
    return breezeOklabToSrgb(mix(labA, labB, u));
}

static inline float breezeHash21(float2 p) {
    float2 q = fract(p * float2(123.34f, 456.21f));
    q += dot(q, q + 45.32f);
    return fract(q.x * q.y);
}

static inline float2 breezeHash22(float2 p) {
    float n = breezeHash21(p);
    return float2(n, breezeHash21(p + float2(n + 17.31f, 31.73f)));
}

static inline float breezeRoundedBoxSDF(float2 p, float2 halfExtent, float radius) {
    float r = min(radius, min(halfExtent.x, halfExtent.y));
    float2 q = abs(p) - (halfExtent - float2(r));
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
}

static inline float breezeOrbField(
    float2 uv,
    float aspect,
    float2 center,
    float radius,
    float2 scaleXY,
    float rotRad
) {
    float2 d = uv - center;
    d.x *= aspect;
    float cs = cos(rotRad);
    float sn = sin(rotRad);
    float2 rotD = float2(d.x * cs - d.y * sn, d.x * sn + d.y * cs);
    rotD /= max(scaleXY, float2(0.2f));
    float dist = length(rotD) / max(radius, 0.05f);
    float falloff = clamp(1.0f - dist, 0.0f, 1.0f);
    return falloff * falloff * (3.0f - 2.0f * falloff);
}

// ============================================================================
// 1. breezeFluidAurora
// Organic 3-color fluid aurora with 5 irrational-frequency elliptical lobes,
// silky domain warp, and 680ms dual-slot OKLab crossfade directly on GPU.
// ============================================================================

[[ stitchable ]] half4 breezeFluidAurora(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float time,
    float blend,
    float lyricDim,
    float4 fromPrimary,
    float4 fromSecondary,
    float4 fromTertiary,
    float4 toPrimary,
    float4 toSecondary,
    float4 toTertiary
) {
    float2 safeSize = max(viewSize, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float u = smoothstep(0.0f, 1.0f, clamp(blend, 0.0f, 1.0f));

    // Perceptual OKLab dual-slot dissolve
    float3 cPrimary = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, u);
    float3 cSecondary = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, u);
    float3 cTertiary = breezeLerpOklab(fromTertiary.rgb, toTertiary.rgb, u);

    // Deep abyssal undertone anchored by the three dissolved hues
    float3 abyssTop = mix(float3(0.024f, 0.039f, 0.078f), cPrimary * 0.26f, 0.55f);
    float3 abyssMid = mix(float3(0.031f, 0.051f, 0.098f), cSecondary * 0.24f, 0.52f);
    float3 abyssBot = mix(float3(0.020f, 0.031f, 0.067f), cTertiary * 0.22f, 0.48f);
    float3 baseBg = mix(mix(abyssTop, abyssMid, smoothstep(0.0f, 0.58f, uv.y)), abyssBot, smoothstep(0.45f, 1.0f, uv.y));

    // Silky subtle domain warp (irrational frequencies ensure zero loop repetition)
    float t = time;
    float2 warp = float2(
        0.045f * sin(uv.y * 3.1f + t * 0.23f) + 0.025f * cos(uv.x * 2.4f - t * 0.17f * BREEZE_PHI),
        0.042f * cos(uv.x * 2.8f + t * 0.19f * BREEZE_SQRT2) + 0.024f * sin(uv.y * 3.3f + t * 0.15f * BREEZE_SQRT3)
    );
    float2 wuv = uv + warp;

    // 5 irrational-frequency drifting aurora lobes matching BreezeMusic's signature aesthetic
    float2 c0 = float2(
        0.34f + 0.22f * cos(t * 0.181f) + 0.09f * sin(t * 0.181f * BREEZE_PHI + 1.1f),
        0.28f + 0.16f * sin(t * 0.149f * BREEZE_SQRT2) + 0.07f * cos(t * 0.113f * BREEZE_SQRT3 + 0.5f)
    );
    float f0 = breezeOrbField(
        wuv, aspect, c0,
        0.64f + 0.09f * sin(t * 0.233f * BREEZE_PHI),
        float2(1.16f + 0.16f * cos(t * 0.137f * BREEZE_SQRT2), 0.88f + 0.14f * sin(t * 0.163f * BREEZE_SQRT3)),
        t * 0.075f + 0.38f * sin(t * 0.089f * BREEZE_PHI)
    ) * (0.48f + 0.09f * sin(t * 0.197f + 0.4f));

    float2 c1 = float2(
        0.72f + 0.20f * sin(t * 0.157f * BREEZE_SQRT2 + 1.4f) + 0.08f * cos(t * 0.127f * BREEZE_SQRT3),
        0.48f + 0.18f * cos(t * 0.167f * BREEZE_PHI + 0.8f) + 0.07f * sin(t * 0.109f * 0.7854f)
    );
    float f1 = breezeOrbField(
        wuv, aspect, c1,
        0.60f + 0.08f * cos(t * 0.211f * BREEZE_SQRT3 + 1.2f),
        float2(0.90f + 0.18f * sin(t * 0.151f * BREEZE_PHI), 1.18f + 0.16f * cos(t * 0.121f * BREEZE_SQRT2)),
        -t * 0.064f + 0.45f * cos(t * 0.073f * BREEZE_SQRT3)
    ) * (0.44f + 0.08f * cos(t * 0.179f + 1.9f));

    float2 c2 = float2(
        0.42f + 0.24f * sin(t * 0.139f * BREEZE_SQRT3 + 2.3f) + 0.08f * cos(t * 0.173f * 0.7854f),
        0.76f + 0.14f * cos(t * 0.143f * BREEZE_SQRT2 + 0.6f) + 0.06f * sin(t * 0.191f * BREEZE_PHI)
    );
    float f2 = breezeOrbField(
        wuv, aspect, c2,
        0.66f + 0.09f * sin(t * 0.193f * BREEZE_SQRT2 + 2.1f),
        float2(1.22f + 0.15f * sin(t * 0.117f * BREEZE_SQRT3), 0.85f + 0.15f * cos(t * 0.149f * BREEZE_PHI)),
        t * 0.054f + 0.33f * sin(t * 0.097f * BREEZE_SQRT2)
    ) * (0.42f + 0.09f * sin(t * 0.161f + 3.1f));

    float2 c3 = float2(
        0.60f - 0.21f * cos(t * 0.163f * 0.7854f + 0.9f) + 0.09f * sin(t * 0.113f * BREEZE_SQRT2),
        0.30f + 0.19f * sin(t * 0.131f * BREEZE_SQRT3 + 2.0f) + 0.06f * cos(t * 0.179f * BREEZE_PHI)
    );
    float f3 = breezeOrbField(
        wuv, aspect, c3,
        0.54f + 0.07f * cos(t * 0.227f * BREEZE_PHI + 0.7f),
        float2(1.12f + 0.18f * cos(t * 0.141f * 0.7854f), 0.92f + 0.16f * sin(t * 0.119f * BREEZE_SQRT2)),
        -t * 0.085f + 0.42f * sin(t * 0.083f * BREEZE_SQRT3)
    ) * (0.28f + 0.07f * cos(t * 0.149f + 2.4f));

    float2 c4 = float2(
        0.50f + 0.18f * cos(t * 0.107f * BREEZE_SQRT3 + 3.7f) + 0.10f * sin(t * 0.169f * BREEZE_PHI),
        0.56f + 0.16f * sin(t * 0.123f * 0.7854f + 1.3f) + 0.08f * cos(t * 0.151f * BREEZE_SQRT2)
    );
    float f4 = breezeOrbField(
        wuv, aspect, c4,
        0.58f + 0.08f * sin(t * 0.173f * BREEZE_SQRT3 + 0.9f),
        float2(1.38f + 0.20f * sin(t * 0.103f * BREEZE_PHI), 0.72f + 0.14f * cos(t * 0.137f * BREEZE_SQRT2)),
        t * 0.045f + 0.56f * cos(t * 0.067f * 0.7854f)
    ) * (0.26f + 0.07f * sin(t * 0.137f + 4.2f));

    // Optical screen-like additive layering that avoids harsh clipping
    float3 glow = cPrimary * f0
                + cSecondary * f1
                + cTertiary * f2
                + mix(cPrimary, cTertiary, 0.55f) * f3
                + mix(cSecondary, cTertiary, 0.45f) * f4;
    float3 col = 1.0f - (1.0f - baseBg) * (1.0f - clamp(glow, 0.0f, 0.88f));

    // Subtle vignette and lyric reading scrim
    float2 vCentered = (uv - 0.5f) * float2(1.0f, 1.15f);
    float vignette = smoothstep(0.95f, 0.25f, length(vCentered));
    col *= mix(0.76f, 1.0f, vignette);
    col = mix(col, float3(0.024f, 0.035f, 0.067f), clamp(lyricDim, 0.0f, 0.80f));

    // Subtle 8-bit anti-banding dither
    float dither = (breezeHash21(position) - 0.5f) / 255.0f;
    col = clamp(col + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(col) * alpha, alpha);
}

// ============================================================================
// 2. breezeRhythmHalo
// Infinite non-repeating OKLab rhythmic soundwave halo driven by 3-band DSP
// energy (low / mid / high) + beat impulse, concentric prism rings, harmonic
// wave filaments (orders 2/3/5/7), and tilted 3D orbital track.
// ============================================================================

[[ stitchable ]] half4 breezeRhythmHalo(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float2 focalNorm,
    float4 timeAndEnergy,
    float4 motionParams,
    float4 fromPrimary,
    float4 fromSecondary,
    float4 fromTertiary,
    float4 toPrimary,
    float4 toSecondary,
    float4 toTertiary
) {
    float2 safeSize = max(viewSize, float2(1.0f));
    float2 uv = position / safeSize;
    float minDim = min(safeSize.x, safeSize.y);

    float t = timeAndEnergy.x;
    float lowE = clamp(timeAndEnergy.y, 0.0f, 1.0f);
    float midE = clamp(timeAndEnergy.z, 0.0f, 1.0f);
    float highE = clamp(timeAndEnergy.w, 0.0f, 1.0f);

    float beat = clamp(motionParams.x, 0.0f, 1.0f);
    float momentum = clamp(motionParams.y, 0.0f, 1.0f);
    float rawBlend = clamp(motionParams.z, 0.0f, 1.0f);
    float lyricDim = clamp(motionParams.w, 0.0f, 0.85f);

    // Radial wavefront OKLab dissolve from inner core to outer backdrop
    float uInner = smoothstep(0.00f, 0.84f, rawBlend);
    float uMid = smoothstep(0.07f, 0.92f, rawBlend);
    float uOuter = smoothstep(0.14f, 1.00f, rawBlend);

    float3 innerP = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, uInner);
    float3 midP = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, uMid);
    float3 midS = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, uMid);
    float3 outerP = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, uOuter);
    float3 outerS = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, uOuter);
    float3 outerT = breezeLerpOklab(fromTertiary.rgb, toTertiary.rgb, uOuter);

    float3 luminousHi = mix(innerP, float3(1.0f, 0.965f, 0.898f), 0.42f);
    float3 crispSec = mix(midS, float3(1.0f), 0.28f);

    // Pixel coordinates relative to cover focal center normalized by baseRadius
    float2 focalPx = focalNorm * safeSize;
    float baseR = (safeSize.x > safeSize.y * 1.12f)
        ? min(safeSize.x * 0.44f, safeSize.y * 0.72f) * 0.44f
        : minDim * 0.34f;
    float2 rel = (position - focalPx) / max(baseR, 1.0f);
    float dist = length(rel);
    float angle = atan2(rel.y, rel.x);

    // L0: Deep space three-color backdrop + drifting eccentric nebula orbs
    float3 col = mix(
        mix(float3(0.020f, 0.031f, 0.071f), outerP * 0.24f, smoothstep(0.0f, 0.35f, uv.y)),
        mix(outerS * 0.20f, float3(0.016f, 0.027f, 0.063f), smoothstep(0.55f, 1.0f, uv.y)),
        smoothstep(0.28f, 0.92f, uv.y)
    );

    float aspect = safeSize.x / safeSize.y;
    float2 amb0 = float2(0.26f + 0.16f * cos(t * 0.119f), 0.24f + 0.14f * sin(t * 0.103f * BREEZE_SQRT2));
    float2 amb1 = float2(0.76f - 0.15f * sin(t * 0.113f * BREEZE_SQRT2 + 1.3f), 0.72f + 0.13f * cos(t * 0.127f * BREEZE_PHI));
    float a0 = breezeOrbField(uv, aspect, amb0, 0.62f, float2(1.2f, 0.88f), t * 0.045f);
    float a1 = breezeOrbField(uv, aspect, amb1, 0.60f, float2(0.90f, 1.18f), -t * 0.040f);
    col += (outerP * a0 * 0.20f + outerS * a1 * 0.18f) * (0.85f + lowE * 0.25f * momentum);

    // L1: Dual-core volumetric low-frequency breathing halo
    float pulse = 0.96f + (0.04f + 0.08f * momentum) * (0.5f + 0.34f * sin(t * 1.73f) + 0.16f * cos(t * 1.73f * BREEZE_PHI + 0.8f));
    float haloScale = mix(pulse, clamp(0.95f + lowE * 0.24f + beat * 0.10f, 0.92f, 1.32f), momentum);
    float coreGlow = exp(-pow(max(dist / (1.18f * haloScale), 1e-6f), 2.1f));
    float outerGlow = exp(-pow(max(dist / (1.88f * haloScale), 1e-6f), 1.8f));
    col += luminousHi * coreGlow * (0.24f + (lowE * 0.18f + beat * 0.08f) * momentum);
    col += mix(midS, outerT, 0.45f) * outerGlow * (0.16f + lowE * 0.12f * momentum);

    // L2: 3 concentric rotating prism energy rings with subtle corona precession
    float detailAtten = 1.0f - lyricDim * 0.45f;
    float innerSweep = t * (0.28f + midE * 0.34f + beat * 0.24f);
    float outerSweep = -t * (0.21f + highE * 0.28f + lowE * 0.16f);

    for (int ring = 1; ring <= 3; ++ring) {
        float rf = float(ring);
        float ringE = (ring == 3) ? (lowE * 0.56f + beat * 0.32f)
                    : (ring == 2) ? (midE * 0.50f + lowE * 0.24f + beat * 0.22f)
                                  : (highE * 0.42f + midE * 0.30f + beat * 0.20f);
        float dynScale = mix(pulse, clamp(0.95f + ringE * 0.24f, 0.92f, 1.26f), momentum);
        float targetR = (0.76f + rf * 0.26f) * dynScale;

        float driftMag = (0.008f + 0.009f * rf) * (0.45f + 0.55f * momentum);
        float2 drift = float2(
            cos(t * (0.17f * rf) + rf * 1.2f) * driftMag,
            sin(t * (0.14f * rf * BREEZE_PHI) + rf * 1.2f) * driftMag
        );
        float rDist = length(rel - drift);
        float rAng = atan2(rel.y - drift.y, rel.x - drift.x);
        float rotAng = (ring == 1) ? (rAng - innerSweep)
                     : (ring == 2) ? (rAng - outerSweep)
                                   : (rAng - innerSweep * 0.62f - 2.0f);

        float sweepWave = 0.5f + 0.5f * sin(rotAng * 2.0f + sin(rotAng) * 0.7f);
        float3 ringCol = (ring == 1) ? mix(innerP, luminousHi, sweepWave)
                       : (ring == 2) ? mix(midP, crispSec, sweepWave)
                                     : mix(outerS, outerT, sweepWave);

        float dEdge = abs(rDist - targetR);
        float coreLine = exp(-breezeSq(dEdge / 0.012f));
        float softHalo = exp(-breezeSq(dEdge / 0.055f));
        float strength = ((0.36f + ringE * 0.28f * momentum) / (0.72f + rf * 0.28f)) * detailAtten;
        col += ringCol * (coreLine * strength + softHalo * strength * 0.30f);

        // Beat chromatic dispersion fringe on middle ring
        if (ring == 2 && beat > 0.04f) {
            float dSplit = abs(rDist - (targetR + 0.015f + beat * 0.030f));
            float splitLine = exp(-breezeSq(dSplit / 0.010f));
            col += outerT * splitLine * beat * 0.26f * detailAtten;
        }
    }

    // L3: Organic 2/3/5/7 harmonic soundwave filaments (inner mid-band + outer high-band)
    float w2 = 0.35f + 0.35f * sin(t * 0.13f);
    float w3 = 0.55f + 0.35f * cos(t * 0.11f * BREEZE_PHI + 0.8f);
    float w5 = 0.50f + 0.38f * sin(t * 0.12f * BREEZE_SQRT2 + 1.6f);
    float w7 = 0.32f + 0.34f * cos(t * 0.14f * BREEZE_SQRT3 + 2.3f);

    float innerAmp = min(0.015f + (midE * 0.034f + lowE * 0.016f) * momentum, 0.062f);
    float innerWaveR = (1.13f + (midE * 0.09f + lowE * 0.06f) * momentum) * (
        1.0f
        + innerAmp * 0.42f * w2 * sin(2.0f * angle + t * 0.45f)
        + innerAmp * w3 * sin(3.0f * angle + t * 0.78f)
        + innerAmp * 0.62f * w5 * sin(5.0f * angle - t * 1.24f + 0.9f)
        + innerAmp * 0.28f * w7 * sin(7.0f * angle + t * 1.76f + 1.8f)
    );
    float dInnerWave = abs(dist - innerWaveR);
    float innerWaveGlow = exp(-breezeSq(dInnerWave / 0.011f)) * 0.38f + exp(-breezeSq(dInnerWave / 0.044f)) * 0.13f;
    col += mix(innerP, luminousHi, 0.5f + 0.5f * sin(angle - innerSweep * 1.15f)) * innerWaveGlow * (0.45f + midE * 0.65f * momentum) * detailAtten;

    float outerAmp = min(0.011f + (highE * 0.026f + midE * 0.014f) * momentum, 0.046f);
    float outerWaveR = (1.41f + (highE * 0.08f + midE * 0.06f) * momentum) * (
        1.0f
        + outerAmp * 0.30f * (1.0f - w2 * 0.5f) * sin(2.0f * angle - t * 0.38f + 1.4f)
        + outerAmp * 0.46f * w3 * sin(3.0f * angle - t * 0.67f + 2.2f)
        + outerAmp * 0.85f * w5 * sin(5.0f * angle + t * 1.13f)
        + outerAmp * 0.58f * w7 * sin(7.0f * angle - t * 1.69f + 1.1f)
    );
    float dOuterWave = abs(dist - outerWaveR);
    float outerWaveGlow = exp(-breezeSq(dOuterWave / 0.009f)) * 0.28f + exp(-breezeSq(dOuterWave / 0.036f)) * 0.10f;
    col += mix(midS, outerT, 0.5f + 0.5f * cos(angle - outerSweep * 0.85f)) * outerWaveGlow * (0.40f + highE * 0.70f * momentum) * detailAtten;

    // L4: Tilted 3D elliptical orbital track with dual-axis nutation
    float tiltRad = (-19.5f + 11.5f * sin(t * 0.16f) + 5.5f * cos(t * 0.11f * BREEZE_PHI)) * (BREEZE_PI / 180.0f);
    float flatRatio = clamp(0.39f + 0.095f * sin(t * 0.13f * BREEZE_SQRT2 + 0.6f), 0.26f, 0.54f);
    float ct = cos(-tiltRad);
    float st = sin(-tiltRad);
    float2 orbitP = float2(rel.x * ct - rel.y * st, (rel.x * st + rel.y * ct) / flatRatio);
    float orbitMajorR = 1.56f + lowE * 0.07f * momentum;
    float dOrbit = abs(length(orbitP) - orbitMajorR) * flatRatio;
    float orbitBand = exp(-breezeSq(dOrbit / 0.011f)) * 0.26f + exp(-breezeSq(dOrbit / 0.042f)) * 0.09f;
    float orbitSweep = 0.5f + 0.5f * sin(atan2(orbitP.y, orbitP.x) - innerSweep * 0.72f);
    col += mix(midS, luminousHi, orbitSweep) * orbitBand * (0.55f + (midE * 0.30f + highE * 0.20f) * momentum) * detailAtten;

    // Lyric dark veil & anti-banding dither
    col = mix(col, float3(0.016f, 0.027f, 0.063f), lyricDim * 0.62f);
    float dither = (breezeHash21(position) - 0.5f) / 255.0f;
    col = clamp(col + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(col) * alpha, alpha);
}

// ============================================================================
// 3. breezeNightStardust
// Pure GPU multi-layer parallax starfield + 3 drifting deep-space nebula clouds.
// Zero CPU particle sprites or allocations; irrational-frequency smooth twinkling.
// ============================================================================

static inline float3 breezeStarLayer(
    float2 uvAspect,
    float gridScale,
    float2 drift,
    float time,
    float layerSeed,
    float3 c0,
    float3 c1,
    float3 c2,
    float glowRadius,
    float brightness
) {
    float2 p = uvAspect * gridScale + drift;
    float2 id = floor(p);
    float2 gv = fract(p) - 0.5f;

    float3 accum = float3(0.0f);
    for (int oy = -1; oy <= 1; ++oy) {
        for (int ox = -1; ox <= 1; ++ox) {
            float2 offs = float2(float(ox), float(oy));
            float2 cell = id + offs;
            float2 rnd = breezeHash22(cell + float2(layerSeed * 19.7f, layerSeed * 43.1f));
            // Keep star density airy and refined (~42% of cells populated)
            if (rnd.x < 0.58f) { continue; }

            float2 starOffset = (rnd - 0.5f) * 0.68f;
            float2 diff = gv - offs - starOffset;
            float d = length(diff);

            float twinkleFreq = 0.55f + rnd.y * 1.45f;
            float twinklePhase = rnd.x * BREEZE_TAU + rnd.y * 11.3f;
            float twinkle = 0.32f + 0.68f * (0.5f + 0.5f * sin(time * twinkleFreq + twinklePhase));

            float sizeScale = 0.65f + fract(rnd.x * 37.3f) * 0.75f;
            float core = smoothstep(glowRadius * 0.32f * sizeScale, 0.0f, d);
            float halo = exp(-d / max(glowRadius * sizeScale, 0.015f)) * 0.42f;

            float colorPick = fract(rnd.x * 13.7f + rnd.y * 7.1f);
            float3 starColor = (colorPick < 0.25f) ? mix(c0, float3(1.0f), 0.48f)
                             : (colorPick < 0.50f) ? mix(c1, float3(1.0f), 0.48f)
                             : (colorPick < 0.72f) ? mix(c2, float3(1.0f), 0.46f)
                             : (colorPick < 0.88f) ? float3(1.0f, 0.96f, 0.90f)
                                                   : float3(0.95f, 0.98f, 1.0f);

            accum += starColor * (core + halo) * twinkle * brightness;
        }
    }
    return accum;
}

[[ stitchable ]] half4 breezeNightStardust(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float time,
    float momentum,
    float blend,
    float lyricDim,
    float4 fromPrimary,
    float4 fromSecondary,
    float4 fromTertiary,
    float4 toPrimary,
    float4 toSecondary,
    float4 toTertiary
) {
    float2 safeSize = max(viewSize, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float u = smoothstep(0.0f, 1.0f, clamp(blend, 0.0f, 1.0f));

    float3 cPrimary = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, u);
    float3 cSecondary = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, u);
    float3 cTertiary = breezeLerpOklab(fromTertiary.rgb, toTertiary.rgb, u);

    // Deep night velvet gradient
    float3 col = mix(
        float3(0.018f, 0.025f, 0.055f),
        float3(0.012f, 0.018f, 0.041f),
        uv.y
    );

    // 3 drifting deep-space nebula clouds
    float t = time;
    float2 n0 = float2(0.30f + 0.11f * cos(t * 0.141f), 0.30f + 0.09f * sin(t * 0.119f * BREEZE_SQRT2));
    float2 n1 = float2(0.72f - 0.10f * sin(t * 0.127f * BREEZE_SQRT2 + 1.2f), 0.64f + 0.09f * cos(t * 0.137f * BREEZE_PHI));
    float2 n2 = float2(0.48f + 0.12f * sin(t * 0.113f * BREEZE_SQRT3 + 2.4f), 0.48f - 0.08f * cos(t * 0.109f * BREEZE_SQRT2));

    float f0 = breezeOrbField(uv, aspect, n0, 0.58f, float2(1.14f, 0.90f), t * 0.036f);
    float f1 = breezeOrbField(uv, aspect, n1, 0.54f, float2(0.92f, 1.15f), -t * 0.033f);
    float f2 = breezeOrbField(uv, aspect, n2, 0.48f, float2(1.18f, 0.86f), t * 0.030f);

    col += cPrimary * f0 * 0.30f + cSecondary * f1 * 0.26f + cTertiary * f2 * 0.24f;

    // 3 parallax star layers drifting with irrational interstellar breeze
    float windAngle = t * 0.0431f + 0.72f * sin(t * 0.0269f);
    float2 windDir = float2(cos(windAngle) * 0.14f, -0.20f + sin(windAngle) * 0.08f);
    float2 uvAspect = float2(uv.x * aspect, uv.y);
    float driftTime = t * (0.45f + 0.55f * clamp(momentum, 0.0f, 1.0f));

    // Far micro-dust, mid soft stars, near bright bokeh stars
    col += breezeStarLayer(uvAspect, 11.5f, windDir * driftTime * 0.45f, t, 1.0f, cPrimary, cSecondary, cTertiary, 0.055f, 0.42f);
    col += breezeStarLayer(uvAspect, 7.2f,  windDir * driftTime * 0.85f, t, 2.0f, cPrimary, cSecondary, cTertiary, 0.072f, 0.62f);
    col += breezeStarLayer(uvAspect, 4.4f,  windDir * driftTime * 1.32f, t, 3.0f, cPrimary, cSecondary, cTertiary, 0.095f, 0.86f);

    // Lyric dark scrim & anti-banding dither
    col = mix(col, float3(0.014f, 0.020f, 0.044f), clamp(lyricDim, 0.0f, 0.78f));
    float dither = (breezeHash21(position) - 0.5f) / 255.0f;
    col = clamp(col + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(col) * alpha, alpha);
}

// ============================================================================
// 4. breezePrismBorder
// 4-layer prismatic chamfered rim for rounded-square album artwork:
//   Layer 1: Soft top specular sheen & subtle corner vignette
//   Layer 2: Outer prismatic chromatic dispersion glow
//   Layer 3: Primary rotating multi-spectral prismatic bevel stroke
//   Layer 4: Inner crystalline secondary refraction hairline
// ============================================================================

[[ stitchable ]] half4 breezePrismBorder(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float cornerRadius,
    float phase,
    float playIntensity,
    float4 primaryColor,
    float4 secondaryColor
) {
    float2 safeSize = max(viewSize, float2(2.0f));
    float2 halfSize = safeSize * 0.5f;
    float2 p = position - halfSize;

    float sdf = breezeRoundedBoxSDF(p, halfSize, cornerRadius);
    // Clip cleanly to the rounded cover silhouette
    float insideMask = 1.0f - smoothstep(-0.75f, 0.75f, sdf);
    if (insideMask <= 0.001f) {
        return half4(0.0h);
    }

    float pEnergy = clamp(playIntensity, 0.0f, 1.0f);
    float3 baseRGB = float3(currentColor.rgb) / max(float(currentColor.a), 0.001f);

    // Angle around cover perimeter rotated by continuous dispersion phase
    float theta = atan2(p.y, p.x) - phase;
    float waveA = 0.5f + 0.5f * cos(theta * 2.0f);
    float waveB = 0.5f + 0.5f * sin(theta * 3.0f + 0.85f);
    float3 prismSpec = mix(
        mix(primaryColor.rgb, secondaryColor.rgb, waveA),
        float3(1.0f, 0.985f, 0.96f),
        0.34f + 0.36f * waveB
    );

    // Layer 1: Subtle top glass sheen & gentle corner depth vignette
    float2 uv = position / safeSize;
    float topSheen = smoothstep(0.45f, 0.0f, uv.y) * 0.075f;
    float edgeDarken = smoothstep(-28.0f, 0.0f, sdf) * 0.09f;
    float3 shaded = baseRGB * (1.0f - edgeDarken) + float3(topSheen);

    // Layer 2: Soft inner prismatic light-bleed halo along bevel
    float bleedBand = exp(-breezeSq(max(-sdf - 1.2f, 0.0f) / 6.5f)) * (0.16f + 0.14f * pEnergy);
    shaded += mix(primaryColor.rgb, secondaryColor.rgb, 0.5f + 0.5f * sin(theta)) * bleedBand;

    // Layer 3: Outer chamfered multi-spectral prismatic bevel rim (~1.8pt stroke)
    float outerRim = exp(-breezeSq((sdf + 1.1f) / 1.15f));
    float outerStrength = (0.58f + 0.34f * pEnergy) * (0.48f + 0.52f * waveA);
    shaded = mix(shaded, prismSpec, clamp(outerRim * outerStrength, 0.0f, 0.92f));

    // Layer 4: Inner crystalline refraction hairline (~2.6pt inset)
    float innerRim = exp(-breezeSq((sdf + 3.0f) / 0.65f));
    float innerStrength = (0.28f + 0.22f * pEnergy) * (0.40f + 0.60f * waveB);
    float3 innerTint = mix(float3(1.0f), secondaryColor.rgb, 0.35f);
    shaded += innerTint * innerRim * innerStrength;

    float finalAlpha = clamp(float(currentColor.a) * insideMask, 0.0f, 1.0f);
    return half4(half3(clamp(shaded, 0.0f, 1.0f)) * half(finalAlpha), half(finalAlpha));
}

// ============================================================================
// 5. breezeGlassTint
// Subtle top specular edge highlight, low-saturation cover tint immersion,
// and delicate corner chromatic dispersion sheen for frosted glass surfaces.
// ============================================================================

[[ stitchable ]] half4 breezeGlassTint(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float cornerRadius,
    float isDark,
    float4 tintColor,
    float4 glassParams
) {
    float alphaIn = float(currentColor.a);
    if (alphaIn <= 0.001f) {
        return currentColor;
    }

    float2 safeSize = max(viewSize, float2(2.0f));
    float2 halfSize = safeSize * 0.5f;
    float2 p = position - halfSize;
    float2 uv = position / safeSize;

    float sdf = breezeRoundedBoxSDF(p, halfSize, cornerRadius);
    float tintStrength = clamp(glassParams.x, 0.0f, 0.45f);
    float edgeSpecular = clamp(glassParams.y, 0.0f, 1.0f);
    float dispersion = clamp(glassParams.z, 0.0f, 0.60f);
    float shimmerPhase = glassParams.w;

    float3 rgb = float3(currentColor.rgb) / alphaIn;

    // Soft low-saturation cover hue infusion
    rgb = mix(rgb, tintColor.rgb, tintStrength * (isDark > 0.5f ? 0.55f : 0.38f));

    // Top-biased glass specular rim + subtle chromatic corner glint
    float rimMask = exp(-breezeSq((sdf + 0.85f) / 1.05f));
    float topBias = clamp(1.15f - uv.y * 1.10f, 0.15f, 1.0f);
    float angle = atan2(p.y, p.x) + shimmerPhase;
    float3 chromaEdge = float3(
        0.5f + 0.5f * cos(angle),
        0.5f + 0.5f * cos(angle + 2.094f),
        0.5f + 0.5f * cos(angle + 4.188f)
    );
    float3 specColor = mix(float3(1.0f), mix(tintColor.rgb, chromaEdge, 0.45f), dispersion);
    float specGain = edgeSpecular * topBias * (isDark > 0.5f ? 0.34f : 0.52f);
    rgb = clamp(rgb + specColor * rimMask * specGain, 0.0f, 1.0f);

    return half4(half3(rgb) * half(alphaIn), half(alphaIn));
}
