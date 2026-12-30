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
    float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031f);
    p3 += dot(p3, float3(p3.y, p3.z, p3.x) + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float breezeIgnDither(float2 p) {
    return fract(52.9829189f * fract(dot(p, float2(0.06711056f, 0.00583715f))));
}

static inline float2 breezeHash22(float2 p) {
    float n = breezeHash21(p);
    return float2(n, breezeHash21(p + float2(n + 17.31f, 31.73f)));
}

static inline float breezeVNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    return mix(
        mix(breezeHash21(i), breezeHash21(i + float2(1.0f, 0.0f)), u.x),
        mix(breezeHash21(i + float2(0.0f, 1.0f)), breezeHash21(i + float2(1.0f, 1.0f)), u.x),
        u.y
    );
}

static inline float breezeFbm2(float2 p) {
    float2x2 m = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    float v = 0.64f * breezeVNoise(p);
    p = m * p * 2.03f + float2(1.7f, 9.2f);
    v += 0.36f * breezeVNoise(p);
    return v;
}

static inline float breezeFbm3(float2 p) {
    float2x2 m = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    float v = 0.56f * breezeVNoise(p);
    p = m * p * 2.02f + float2(1.7f, 9.2f);
    v += 0.29f * breezeVNoise(p);
    p = m * p * 2.04f + float2(8.3f, 2.8f);
    v += 0.15f * breezeVNoise(p);
    return v;
}

static inline float breezeSmin(float a, float b, float k) {
    float h = clamp(0.5f + 0.5f * (b - a) / max(k, 1e-4f), 0.0f, 1.0f);
    return mix(b, a, h) - k * h * (1.0f - h);
}

static inline float breezeBlobSdf(float2 wp, float2 center, float radius, float angleRad, float stretch) {
    float2 rel = wp - center;
    float c = cos(angleRad);
    float s = sin(angleRad);
    float2 rot = float2(rel.x * c + rel.y * s, -rel.x * s + rel.y * c);
    float safeStretch = max(stretch, 1.0f);
    rot = float2(rot.x / safeStretch, rot.y * sqrt(safeStretch));
    return length(rot) - radius;
}

static inline float3 breezeScreen(float3 base, float3 layer) {
    return base + (float3(1.0f) - base) * clamp(layer, 0.0f, 1.0f);
}

static inline float3 breezeSoftKneeDark(float3 col) {
    float maxCh = max(col.r, max(col.g, col.b));
    float chKnee = 0.78f;
    float chCeil = 0.92f;
    if (maxCh > chKnee) {
        float over = (maxCh - chKnee) / (chCeil - chKnee);
        float mappedMax = chKnee + (chCeil - chKnee) * (over / (1.0f + over));
        col *= (mappedMax / max(maxCh, 0.001f));
    }
    float luma = dot(col, float3(0.2126f, 0.7152f, 0.0722f));
    float lKnee = 0.64f;
    float lCeil = 0.78f;
    if (luma > lKnee) {
        float overL = (luma - lKnee) / (lCeil - lKnee);
        float mappedL = lKnee + (lCeil - lKnee) * (overL / (1.0f + overL));
        col *= (mappedL / max(luma, 0.001f));
    }
    return clamp(col, 0.0f, 1.0f);
}

static inline float breezeCapsuleSDF(float2 p, float tipX, float centerY, float halfH) {
    float r = max(halfH, 0.5f);
    float x0 = min(r, tipX * 0.5f);
    float x1 = max(x0, tipX - r);
    float clampedX = clamp(p.x, x0, x1);
    return length(float2(p.x - clampedX, p.y - centerY)) - r;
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
// "2 Primary + 1 Secondary" 3-blob liquid silk aurora with dual-layer 2/3-oct
// FBM domain warp, polynomial smin smooth union, FBM silk caustic fold ridges,
// low-frequency micro-breathing, soft-knee dark compression, and IGN dithering.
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
    float2 safeRes = max(viewSize, float2(1.0f));
    float2 uv = position / safeRes;
    float minDim = min(safeRes.x, safeRes.y);
    float2 axisScale = mix(float2(1.0f), safeRes / max(minDim, 1.0f), 0.56f);
    float2 p = (uv - 0.5f) * axisScale;
    float u = smoothstep(0.0f, 1.0f, clamp(blend, 0.0f, 1.0f));

    // Perceptual OKLab dual-slot dissolve
    float3 c0 = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, u);
    float3 c1 = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, u);
    float3 c2 = breezeLerpOklab(fromTertiary.rgb, toTertiary.rgb, u);

    float3 bgTop = mix(float3(0.022f, 0.036f, 0.072f), c0 * 0.24f, 0.52f);
    float3 bgBot = mix(float3(0.018f, 0.029f, 0.060f), c2 * 0.22f, 0.48f);
    float3 c0Edge = mix(c0, bgTop, 0.34f);
    float3 c1Edge = mix(c1, bgBot, 0.34f);
    float3 c2Edge = mix(c2, bgBot, 0.38f);
    float3 cBridge = mix(c0, c1, 0.50f);

    // Dual-layer FBM domain warp (smooth liquid silk motion)
    float t = time * 0.24f;
    float2 q = float2(
        breezeFbm2(p * 1.36f + float2(t * 0.42f, -t * 0.28f)),
        breezeFbm2(p * 1.36f + float2(-t * 0.31f, t * 0.36f) + float2(5.2f, 1.3f))
    );
    float2 r = float2(
        breezeFbm3(p * 1.84f + 1.28f * q + float2(1.7f, 9.2f) + float2(t * 0.23f, -t * 0.18f)),
        breezeFbm3(p * 1.84f + 1.28f * q + float2(8.3f, 2.8f) + float2(-t * 0.19f, t * 0.22f))
    );
    float2 wp = p + (r - 0.5f) * 0.35f + (q - 0.5f) * 0.13f;

    // 3 irrational-frequency physical blobs ("2 primary + 1 secondary") with subtle breathing
    float microBreath = 0.5f + 0.5f * sin(time * 0.62f + 0.35f * cos(time * 0.31f * BREEZE_PHI));
    float2 b0Uv = float2(
        0.31f + 0.20f * cos(time * 0.167f) + 0.07f * sin(time * 0.143f * BREEZE_PHI + 1.1f),
        0.28f + 0.15f * sin(time * 0.149f * BREEZE_SQRT2) + 0.06f * cos(time * 0.113f * BREEZE_SQRT3)
    );
    float2 b1Uv = float2(
        0.70f + 0.18f * sin(time * 0.151f * BREEZE_SQRT2 + 1.4f) + 0.07f * cos(time * 0.121f * BREEZE_SQRT3),
        0.64f + 0.16f * cos(time * 0.157f * BREEZE_PHI + 0.8f) + 0.05f * sin(time * 0.109f)
    );
    float2 b2Uv = float2(
        0.48f + 0.20f * sin(time * 0.131f * BREEZE_SQRT3 + 2.3f),
        0.52f + 0.16f * cos(time * 0.139f * BREEZE_SQRT2 + 0.6f)
    );

    float2 b0 = (b0Uv - 0.5f) * axisScale;
    float2 b1 = (b1Uv - 0.5f) * axisScale;
    float2 b2 = (b2Uv - 0.5f) * axisScale;

    float d0 = breezeBlobSdf(wp, b0, 0.38f + 0.03f * microBreath, time * 0.075f, 1.24f + 0.12f * cos(time * 0.13f));
    float d1 = breezeBlobSdf(wp, b1, 0.36f + 0.03f * (1.0f - microBreath), -time * 0.064f, 1.20f + 0.12f * sin(time * 0.14f));
    float d2 = breezeBlobSdf(wp, b2, 0.32f + 0.025f * sin(time * 0.43f), time * 0.052f, 1.18f + 0.10f * cos(time * 0.11f));

    // Polynomial smin smooth union
    float kMerge = 0.32f;
    float d01 = breezeSmin(d0, d1, kMerge);
    float dAll = breezeSmin(d01, d2, kMerge);

    float w0 = exp(-max(0.0f, d0 + 0.22f) * 4.3f);
    float w1 = exp(-max(0.0f, d1 + 0.22f) * 4.3f);
    float w2 = exp(-max(0.0f, d2 + 0.20f) * 4.6f) * 0.82f;
    float wSum = w0 + w1 + w2 + 0.0001f;

    float core0 = smoothstep(0.15f, -0.22f, d0);
    float core1 = smoothstep(0.15f, -0.22f, d1);
    float core2 = smoothstep(0.12f, -0.20f, d2) * 0.84f;
    float coreMask = clamp(1.0f - (1.0f - core0) * (1.0f - core1) * (1.0f - core2), 0.0f, 1.0f);

    float grad0 = clamp(0.24f + 0.76f * core0 + 0.14f * (q.x - 0.5f), 0.0f, 1.0f);
    float grad1 = clamp(0.24f + 0.76f * core1 + 0.14f * (r.y - 0.5f), 0.0f, 1.0f);
    float grad2 = clamp(0.22f + 0.78f * core2 + 0.14f * (q.y - 0.5f), 0.0f, 1.0f);

    float3 g0 = mix(c0Edge, c0, grad0);
    float3 g1 = mix(c1Edge, c1, grad1);
    float3 g2 = mix(c2Edge, c2, grad2);
    float3 blobColor = (g0 * w0 + g1 * w1 + g2 * w2) / wSum;

    float overlap = smoothstep(0.08f, 0.72f, (w0 * w1 + w1 * w2 + w2 * w0) * 4.2f);
    float3 bridgeTint = mix(blobColor, cBridge, 0.42f);
    float3 mergedColor = mix(blobColor, bridgeTint, overlap * 0.52f);

    float bodyMask = smoothstep(0.38f, -0.20f, dAll);
    float wispMask = smoothstep(0.66f, -0.02f, dAll) * (0.35f + 0.65f * r.x);
    float gasDensity = clamp(wispMask * 0.28f + bodyMask * 0.68f + coreMask * 0.21f, 0.0f, 0.95f);

    // FBM silk caustic ridges (zero pow() calls)
    float foldA = sin((wp.x * 2.85f - wp.y * 2.15f) + r.x * 4.40f - q.y * 2.60f + t * 0.42f);
    float foldB = cos((wp.x * 1.95f + wp.y * 3.05f) + q.x * 3.60f + r.y * 2.35f - t * 0.34f);
    float ridgeA = max(0.0f, 1.0f - abs(foldA));
    float ridgeA2 = ridgeA * ridgeA;
    float ridgeB = max(0.0f, 1.0f - abs(foldB));
    float ridgeB2 = ridgeB * ridgeB;
    float silkRidge = (ridgeA2 * ridgeA * sqrt(ridgeA)) * 0.62f + (ridgeB2 * ridgeB2) * 0.44f;
    float contourRim = smoothstep(0.28f, -0.05f, abs(dAll)) * bodyMask;

    float breathGlow = 1.0f + 0.14f * microBreath;
    float3 silkTint = mix(mergedColor, cBridge, 0.46f);
    float3 silkHighlight = mix(silkTint, float3(1.0f), 0.18f);

    float bgMix = smoothstep(0.0f, 1.0f, uv.y + (q.y - 0.5f) * 0.16f);
    float3 stage = mix(bgTop, bgBot, bgMix);
    stage = mix(stage, mergedColor * 0.92f, gasDensity);
    stage = breezeScreen(stage, mergedColor * ((coreMask * 0.13f + overlap * 0.14f) * breathGlow));
    stage = breezeScreen(stage, silkHighlight * (silkRidge * (bodyMask * 0.14f + overlap * 0.10f) * breathGlow));
    stage = breezeScreen(stage, silkTint * (contourRim * 0.075f * breathGlow));

    float vig = smoothstep(1.48f, 0.24f, length(p));
    stage *= mix(0.75f, 1.0f, vig);
    stage = mix(stage, float3(0.022f, 0.032f, 0.062f), clamp(lyricDim, 0.0f, 0.80f));
    stage = breezeSoftKneeDark(stage);

    // IGN blue-noise anti-banding dither
    float dither = (breezeIgnDither(position) - 0.5f) * (1.8f / 255.0f);
    stage = clamp(stage + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(stage) * alpha, alpha);
}

// ============================================================================
// 2. breezeRhythmHalo
// SCREEN optical corona compositing (zero linear-add washout), trailing beat
// shockwaves, concentric prism rings, harmonic wave filaments (orders 2/3/5/7),
// tilted 3D orbital track with dual counter-orbiting luminous light beads,
// and resonant periphery stardust sparkles.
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

    // L0: Deep space three-color backdrop + drifting eccentric nebula orbs (SCREEN blended)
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
    col = breezeScreen(col, (outerP * a0 * 0.22f + outerS * a1 * 0.20f) * (0.85f + lowE * 0.25f * momentum));

    // L1: Dual-core volumetric low-frequency SCREEN optical corona
    float pulse = 0.96f + (0.04f + 0.08f * momentum) * (0.5f + 0.34f * sin(t * 1.73f) + 0.16f * cos(t * 1.73f * BREEZE_PHI + 0.8f));
    float haloScale = mix(pulse, clamp(0.95f + lowE * 0.24f + beat * 0.10f, 0.92f, 1.32f), momentum);
    float dCoreN = dist / (1.18f * haloScale);
    float dOuterN = dist / (1.88f * haloScale);
    float coreGlow = exp(-dCoreN * dCoreN * 1.05f);
    float outerGlow = exp(-dOuterN * dOuterN * 0.92f);
    col = breezeScreen(col, luminousHi * coreGlow * (0.26f + (lowE * 0.19f + beat * 0.10f) * momentum));
    col = breezeScreen(col, mix(midS, outerT, 0.45f) * outerGlow * (0.18f + lowE * 0.14f * momentum));

    // L1.5: Trailing expanding beat shockwaves (2 staggered damped wavefronts)
    float detailAtten = 1.0f - lyricDim * 0.45f;
    for (int sw = 0; sw < 2; ++sw) {
        float phaseSw = fract(t * 0.34f + float(sw) * 0.50f);
        float shockR = 0.84f + phaseSw * (1.28f + lowE * 0.22f);
        float shockFade = (1.0f - phaseSw) * (1.0f - phaseSw) * smoothstep(0.0f, 0.08f, phaseSw);
        float dShock = abs(dist - shockR);
        float shockTrail = exp(-breezeSq(dShock / (0.018f + phaseSw * 0.036f)));
        float shockEnergy = (0.12f + beat * 0.46f + lowE * 0.18f) * momentum * detailAtten;
        float3 shockCol = (sw == 0) ? mix(luminousHi, crispSec, phaseSw) : mix(midS, outerT, phaseSw);
        col = breezeScreen(col, shockCol * shockTrail * shockFade * shockEnergy);
    }

    // L2: 3 concentric rotating prism energy rings with SCREEN corona compositing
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
        float strength = ((0.38f + ringE * 0.30f * momentum) / (0.72f + rf * 0.28f)) * detailAtten;
        col = breezeScreen(col, ringCol * (coreLine * strength + softHalo * strength * 0.32f));

        if (ring == 2 && beat > 0.04f) {
            float dSplit = abs(rDist - (targetR + 0.015f + beat * 0.030f));
            float splitLine = exp(-breezeSq(dSplit / 0.010f));
            col = breezeScreen(col, outerT * splitLine * beat * 0.28f * detailAtten);
        }
    }

    // L3: Organic 2/3/5/7 harmonic soundwave filaments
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
    float innerWaveGlow = exp(-breezeSq(dInnerWave / 0.011f)) * 0.40f + exp(-breezeSq(dInnerWave / 0.044f)) * 0.14f;
    col = breezeScreen(col, mix(innerP, luminousHi, 0.5f + 0.5f * sin(angle - innerSweep * 1.15f)) * innerWaveGlow * (0.45f + midE * 0.65f * momentum) * detailAtten);

    float outerAmp = min(0.011f + (highE * 0.026f + midE * 0.014f) * momentum, 0.046f);
    float outerWaveR = (1.41f + (highE * 0.08f + midE * 0.06f) * momentum) * (
        1.0f
        + outerAmp * 0.30f * (1.0f - w2 * 0.5f) * sin(2.0f * angle - t * 0.38f + 1.4f)
        + outerAmp * 0.46f * w3 * sin(3.0f * angle - t * 0.67f + 2.2f)
        + outerAmp * 0.85f * w5 * sin(5.0f * angle + t * 1.13f)
        + outerAmp * 0.58f * w7 * sin(7.0f * angle - t * 1.69f + 1.1f)
    );
    float dOuterWave = abs(dist - outerWaveR);
    float outerWaveGlow = exp(-breezeSq(dOuterWave / 0.009f)) * 0.30f + exp(-breezeSq(dOuterWave / 0.036f)) * 0.11f;
    col = breezeScreen(col, mix(midS, outerT, 0.5f + 0.5f * cos(angle - outerSweep * 0.85f)) * outerWaveGlow * (0.40f + highE * 0.70f * momentum) * detailAtten);

    // L4: Tilted 3D elliptical orbital track + dual counter-orbiting luminous light beads
    float tiltRad = (-19.5f + 11.5f * sin(t * 0.16f) + 5.5f * cos(t * 0.11f * BREEZE_PHI)) * (BREEZE_PI / 180.0f);
    float flatRatio = clamp(0.39f + 0.095f * sin(t * 0.13f * BREEZE_SQRT2 + 0.6f), 0.26f, 0.54f);
    float ct = cos(-tiltRad);
    float st = sin(-tiltRad);
    float2 orbitP = float2(rel.x * ct - rel.y * st, (rel.x * st + rel.y * ct) / flatRatio);
    float orbitMajorR = 1.56f + lowE * 0.07f * momentum;
    float dOrbit = abs(length(orbitP) - orbitMajorR) * flatRatio;
    float orbitBand = exp(-breezeSq(dOrbit / 0.011f)) * 0.28f + exp(-breezeSq(dOrbit / 0.042f)) * 0.10f;
    float orbitAngle = atan2(orbitP.y, orbitP.x);
    float orbitSweep = 0.5f + 0.5f * sin(orbitAngle - innerSweep * 0.72f);
    col = breezeScreen(col, mix(midS, luminousHi, orbitSweep) * orbitBand * (0.55f + (midE * 0.30f + highE * 0.20f) * momentum) * detailAtten);

    // Dual counter-orbiting light beads with comet trail
    float beadA = t * 0.62f + beat * 0.18f;
    float beadB = -t * 0.48f + BREEZE_PI;
    float2 beadPosA = float2(cos(beadA), sin(beadA)) * orbitMajorR;
    float2 beadPosB = float2(cos(beadB), sin(beadB)) * orbitMajorR;
    float dBeadA = length((orbitP - beadPosA) * float2(1.0f, flatRatio));
    float dBeadB = length((orbitP - beadPosB) * float2(1.0f, flatRatio));
    float beadGlowA = exp(-breezeSq(dBeadA / 0.036f)) * 0.92f + exp(-breezeSq(dBeadA / 0.115f)) * 0.34f;
    float beadGlowB = exp(-breezeSq(dBeadB / 0.032f)) * 0.80f + exp(-breezeSq(dBeadB / 0.105f)) * 0.28f;
    col = breezeScreen(col, mix(luminousHi, float3(1.0f), 0.48f) * beadGlowA * (0.58f + (highE * 0.35f + beat * 0.22f) * momentum) * detailAtten);
    col = breezeScreen(col, mix(crispSec, float3(1.0f), 0.36f) * beadGlowB * (0.50f + (midE * 0.32f + beat * 0.18f) * momentum) * detailAtten);

    // L5: Resonant periphery stardust sparkles responding to high-frequency energy
    float2 sparkGrid = rel * 2.85f + float2(t * 0.045f, -t * 0.038f);
    float2 sId = floor(sparkGrid);
    float2 sGv = fract(sparkGrid) - 0.5f;
    float2 sRnd = breezeHash22(sId + float2(17.1f, 31.4f));
    if (sRnd.x > 0.68f) {
        float2 sDiff = sGv - (sRnd - 0.5f) * 0.62f;
        float sDist = length(sDiff);
        float radialMask = smoothstep(0.95f, 1.35f, dist) * smoothstep(2.45f, 1.70f, dist);
        float sTwinkle = 0.35f + 0.65f * (0.5f + 0.5f * sin(t * (1.8f + sRnd.y * 2.4f) + sRnd.x * BREEZE_TAU));
        float spark = exp(-sDist / 0.045f) * radialMask * sTwinkle * (0.24f + highE * 0.56f * momentum) * detailAtten;
        col = breezeScreen(col, mix(luminousHi, crispSec, sRnd.y) * spark);
    }

    // Lyric dark veil, soft knee & IGN anti-banding dither
    col = mix(col, float3(0.016f, 0.027f, 0.063f), lyricDim * 0.62f);
    col = breezeSoftKneeDark(col);
    float dither = (breezeIgnDither(position) - 0.5f) * (1.8f / 255.0f);
    col = clamp(col + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(col) * alpha, alpha);
}

// ============================================================================
// 3. breezeNightStardust
// Galactic Milky Way diagonal dust band + dark cosmic dust rift + 3 wispy FBM
// nebulae + 3 parallax star layers with crisp 4-point cross diffraction spikes
// and high-frequency twinkling + IGN blue-noise dithering.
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
    float brightness,
    bool enableCrossSpike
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
            if (rnd.x < 0.58f) { continue; }

            float2 starOffset = (rnd - 0.5f) * 0.68f;
            float2 diff = gv - offs - starOffset;
            float d = length(diff);

            // High-frequency crisp starlight scintillation
            float twinkleFreq = 0.95f + rnd.y * 2.25f;
            float twinklePhase = rnd.x * BREEZE_TAU + rnd.y * 11.3f;
            float twWave = 0.5f + 0.5f * sin(time * twinkleFreq + twinklePhase);
            float twinkle = 0.28f + 0.72f * (twWave * twWave);

            float sizeScale = 0.65f + fract(rnd.x * 37.3f) * 0.75f;
            float core = smoothstep(glowRadius * 0.30f * sizeScale, 0.0f, d);
            float halo = exp(-d / max(glowRadius * sizeScale, 0.014f)) * 0.44f;

            // Sharp 4-point optical diffraction cross spikes on hero stars
            float spike = 0.0f;
            if (enableCrossSpike && rnd.x > 0.76f) {
                float spikeLen = glowRadius * 2.45f * sizeScale;
                float spikeThin = max(glowRadius * 0.095f, 0.004f);
                float hArm = exp(-abs(diff.y) / spikeThin) * exp(-abs(diff.x) / spikeLen);
                float vArm = exp(-abs(diff.x) / spikeThin) * exp(-abs(diff.y) / spikeLen);
                spike = (hArm + vArm) * 0.65f;
            }

            float colorPick = fract(rnd.x * 13.7f + rnd.y * 7.1f);
            float3 starColor = (colorPick < 0.25f) ? mix(c0, float3(1.0f), 0.52f)
                             : (colorPick < 0.50f) ? mix(c1, float3(1.0f), 0.52f)
                             : (colorPick < 0.72f) ? mix(c2, float3(1.0f), 0.48f)
                             : (colorPick < 0.88f) ? float3(1.0f, 0.96f, 0.90f)
                                                   : float3(0.95f, 0.98f, 1.0f);

            accum += starColor * (core + halo + spike) * twinkle * brightness;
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
    float2 safeRes = max(viewSize, float2(1.0f));
    float2 uv = position / safeRes;
    float aspect = safeRes.x / safeRes.y;
    float minDim = min(safeRes.x, safeRes.y);
    float2 axisScale = mix(float2(1.0f), safeRes / max(minDim, 1.0f), 0.58f);
    float2 p = (uv - 0.5f) * axisScale;
    float u = smoothstep(0.0f, 1.0f, clamp(blend, 0.0f, 1.0f));

    float3 cPrimary = breezeLerpOklab(fromPrimary.rgb, toPrimary.rgb, u);
    float3 cSecondary = breezeLerpOklab(fromSecondary.rgb, toSecondary.rgb, u);
    float3 cTertiary = breezeLerpOklab(fromTertiary.rgb, toTertiary.rgb, u);
    float3 cBand = mix(mix(cPrimary, cSecondary, 0.50f), float3(0.86f, 0.91f, 1.0f), 0.34f);

    float t = time * 0.095f;
    float3 stage = mix(
        float3(0.014f, 0.020f, 0.048f),
        float3(0.009f, 0.014f, 0.036f),
        smoothstep(0.0f, 1.0f, uv.y)
    );

    // Galactic Milky Way diagonal dust band & dark cosmic dust rift (ported from StarlightNebulaAgsl)
    float2 gal = float2(p.x * 0.883f - p.y * 0.469f, p.x * 0.469f + p.y * 0.883f);
    float warp1 = breezeFbm3(gal * 2.15f + float2(t * 0.22f, -t * 0.14f));
    float warp2 = breezeFbm3(gal * 3.85f + float2(warp1 * 1.45f - t * 0.16f, t * 0.19f));
    float dustLane = breezeFbm3(gal * 4.40f + float2(-warp1 * 1.25f + 4.1f, warp2 * 0.95f - t * 0.11f));

    float bandCoord = gal.y + (warp1 - 0.5f) * 0.28f + sin(gal.x * 2.2f + t * 0.25f) * 0.05f;
    float bandCoordSq = bandCoord * bandCoord;
    float bandEnv = exp(-bandCoordSq * 7.8f);
    float filament = smoothstep(0.24f, 0.82f, warp2) * (0.58f + 0.42f * warp1);
    float darkRift = 1.0f - smoothstep(0.36f, 0.72f, dustLane) * exp(-bandCoordSq * 24.0f) * 0.56f;
    float galaxyMask = bandEnv * filament * darkRift;
    float3 galaxyTint = mix(cBand, cPrimary, smoothstep(-0.6f, 0.6f, gal.x));
    stage = breezeScreen(stage, galaxyTint * (galaxyMask * 0.34f));

    // 3 drifting wispy FBM nebula clouds
    float2 cloudWarp = float2((warp1 - 0.5f) * 0.22f, (warp2 - 0.5f) * 0.22f);
    float2 c0 = (float2(0.30f + 0.11f * cos(time * 0.141f), 0.30f + 0.09f * sin(time * 0.119f * BREEZE_SQRT2)) - 0.5f) * axisScale;
    float2 c1 = (float2(0.72f - 0.10f * sin(time * 0.127f * BREEZE_SQRT2 + 1.2f), 0.64f + 0.09f * cos(time * 0.137f * BREEZE_PHI)) - 0.5f) * axisScale;
    float2 c2 = (float2(0.48f + 0.12f * sin(time * 0.113f * BREEZE_SQRT3 + 2.4f), 0.48f - 0.08f * cos(time * 0.109f * BREEZE_SQRT2)) - 0.5f) * axisScale;

    float2 dv0 = (p + cloudWarp) - c0;
    float2 dv1 = (p - cloudWarp * 0.85f) - c1;
    float2 dv2 = (p + cloudWarp * 0.70f) - c2;
    float d0Sq = dot(dv0, dv0) / (0.46f * 0.46f);
    float d1Sq = dot(dv1, dv1) / (0.44f * 0.44f);
    float d2Sq = dot(dv2, dv2) / (0.40f * 0.40f);

    float n0 = exp(-d0Sq * 2.35f) * (0.48f + 0.52f * warp2);
    float n1 = exp(-d1Sq * 2.35f) * (0.48f + 0.52f * warp1);
    float n2 = exp(-d2Sq * 2.50f) * (0.45f + 0.55f * dustLane);
    stage = breezeScreen(stage, cPrimary * (n0 * 0.25f));
    stage = breezeScreen(stage, cSecondary * (n1 * 0.22f));
    stage = breezeScreen(stage, cTertiary * (n2 * 0.19f));

    // 3 parallax star layers with sharp 4-point optical diffraction spikes on near/mid hero stars
    float windAngle = time * 0.0431f + 0.72f * sin(time * 0.0269f);
    float2 windDir = float2(cos(windAngle) * 0.14f, -0.20f + sin(windAngle) * 0.08f);
    float2 uvAspect = float2(uv.x * aspect, uv.y);
    float driftTime = time * (0.45f + 0.55f * clamp(momentum, 0.0f, 1.0f));

    float3 stars = breezeStarLayer(uvAspect, 12.0f, windDir * driftTime * 0.45f, time, 1.0f, cPrimary, cSecondary, cTertiary, 0.050f, 0.44f, false)
                 + breezeStarLayer(uvAspect, 7.4f,  windDir * driftTime * 0.85f, time, 2.0f, cPrimary, cSecondary, cTertiary, 0.068f, 0.66f, true)
                 + breezeStarLayer(uvAspect, 4.5f,  windDir * driftTime * 1.32f, time, 3.0f, cPrimary, cSecondary, cTertiary, 0.088f, 0.90f, true);
    stage = breezeScreen(stage, stars);

    float vig = smoothstep(1.52f, 0.20f, length(p));
    stage *= mix(0.76f, 1.0f, vig);
    stage = mix(stage, float3(0.014f, 0.020f, 0.044f), clamp(lyricDim, 0.0f, 0.78f));
    float dither = (breezeIgnDither(position) - 0.5f) * (1.8f / 255.0f);
    stage = clamp(stage + dither, 0.0f, 1.0f);

    half alpha = currentColor.a;
    return half4(half3(stage) * alpha, alpha);
}

// ============================================================================
// 4. breezeCometWaveguide
// Zero-pow() SDF condensed-light waveguide for the dotless comet progress bar
// (1:1 Metal port of Android's CondensedLightWaveguideAgsl):
//   - Capsule SDF with Schlick Fresnel via om2 * om2 (zero pow())
//   - Left-to-right progressive luminous condensation into incandescent white tip blade
//   - Beer-Lambert cylindrical optical belly shading & prism edge glints
//   - Asymmetric Gaussian chasing soliton + headSurge tip resonance
// ============================================================================

[[ stitchable ]] half4 breezeCometWaveguide(
    float2 position,
    half4 currentColor,
    float2 viewSize,
    float4 geom,
    float4 wave,
    float4 colA,
    float4 colB,
    float4 colTip
) {
    float safeW = max(viewSize.x, 1.0f);
    float tipX = min(geom.x, safeW);
    float centerY = geom.y;
    float halfH = max(geom.z, 0.75f);
    float dragFactor = clamp(geom.w, 0.0f, 1.0f);

    if (tipX <= 0.5f) {
        return half4(0.0h);
    }

    float d = breezeCapsuleSDF(position, tipX, centerY, halfH);
    float bodyMask = 1.0f - smoothstep(-0.75f, 0.65f, d);
    // Soft outer optical bloom hugging the waveguide edge
    float outerHalo = exp(-max(d, 0.0f) / max(halfH * (1.55f + 0.45f * dragFactor), 2.5f));
    float u = clamp(position.x / max(tipX, 1.0f), 0.0f, 1.0f);
    float u2 = u * u;
    float u4 = u2 * u2;
    float u8 = u4 * u4;

    if (bodyMask <= 0.002f && outerHalo <= 0.01f) {
        return half4(0.0h);
    }

    float solitonX = wave.x;
    float solitonAlpha = clamp(wave.y, 0.0f, 1.0f);
    float pulseIntensity = clamp(wave.z, 0.0f, 1.0f);
    float headSurge = clamp(wave.w, 0.0f, 1.0f);

    // Cylindrical glass-tube normal & zero-pow() Schlick Fresnel (om^4 = om2 * om2)
    float vNorm = clamp((position.y - centerY) / halfH, -1.0f, 1.0f);
    float nz = sqrt(max(0.0f, 1.0f - vNorm * vNorm));
    float om = 1.0f - nz;
    float om2 = om * om;
    float fresnel = om2 * om2;

    // Beer-Lambert belly shading + crisp upper filament highlight
    float bellyShade = mix(0.72f, 1.0f, nz);
    float topGlint = exp(-breezeSq((vNorm + 0.46f) / 0.34f)) * (0.34f + 0.22f * dragFactor);

    // Left-to-right luminous condensation into white-hot incandescent tip blade (NO solid circle!)
    float3 baseTint = mix(colA.rgb, colB.rgb, smoothstep(0.08f, 0.88f, u));
    float tipBlade = smoothstep(max(0.0f, tipX - max(halfH * 5.4f, 14.0f)), tipX, position.x);
    float tipHeat = clamp(u8 * 0.55f + tipBlade * tipBlade * (0.68f + 0.26f * dragFactor + 0.22f * headSurge), 0.0f, 1.0f);
    float3 bodyCol = mix(baseTint * bellyShade, colTip.rgb, tipHeat * 0.82f);
    bodyCol = mix(bodyCol, float3(1.0f), tipBlade * tipBlade * (0.58f + 0.26f * headSurge + 0.16f * dragFactor));

    // Prism edge dispersion along waveguide walls
    float3 prismWarm = mix(colB.rgb, float3(1.0f, 0.94f, 0.82f), 0.45f);
    float3 prismCool = mix(colA.rgb, float3(0.76f, 0.96f, 1.0f), 0.45f);
    float3 prismEdge = mix(prismCool, prismWarm, step(0.0f, vNorm));
    bodyCol += prismEdge * fresnel * (0.32f + 0.24f * u + 0.18f * dragFactor);
    bodyCol += float3(1.0f) * topGlint * (0.45f + 0.55f * u2);

    // Asymmetric Gaussian chasing soliton (steep leading edge, graceful trailing wake)
    float dx = (position.x - solitonX) / max(halfH * 5.2f, 16.0f);
    float invSigma = (dx < 0.0f) ? 2.55f : 5.60f;
    float soliton = exp(-dx * dx * invSigma * invSigma) * solitonAlpha * (0.65f + 0.35f * pulseIntensity);
    bodyCol = mix(bodyCol, float3(1.0f), clamp(soliton * 0.72f, 0.0f, 0.88f));

    // Composite crisp waveguide interior with delicate outer condensed-light aura
    float haloAlpha = outerHalo * (0.14f + 0.26f * u2 + 0.22f * tipBlade + 0.14f * soliton + 0.12f * dragFactor) * (1.0f - bodyMask);
    float3 haloCol = mix(colB.rgb, colTip.rgb, tipBlade * 0.75f + soliton * 0.40f);
    float outAlpha = clamp(bodyMask + haloAlpha, 0.0f, 1.0f);
    float3 outRGB = clamp(bodyCol * bodyMask + haloCol * haloAlpha, 0.0f, 1.0f);

    return half4(half3(outRGB), half(outAlpha));
}

// ============================================================================
// 5. breezePrismBorder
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
