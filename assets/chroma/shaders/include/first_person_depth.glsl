#ifndef CHROMA_FIRST_PERSON_DEPTH
#define CHROMA_FIRST_PERSON_DEPTH

// Reserve the last 16 D32F values below 1.0. They remain above the existing
// 0.999999 cutoff for shadow casters, vacancy evidence, and normal reconstruction.
// Exactly 1.0 is still the unlit always-on-top and OIT sentinel.
const uint CHROMA_OVERLAY_DEPTH = 0x3f800000u;
const uint CHROMA_HAND_DEPTH_LEVELS = 16u;

float chromaIntegrateFirstPersonDepth(float depth) {
    // The first-person projection has a 0.05-block near plane. Tag close
    // integrated pixels only; distant overlays and explicit sentinels stay unlit.
    if (depth < 0.025 || depth >= 0.999999) return 1.0;
    float eyeDepth = 0.05 / depth;
    uint level = uint(clamp(floor((eyeDepth - 0.05) * 8.0 + 0.5),
                            0.0, float(CHROMA_HAND_DEPTH_LEVELS - 1u)));
    return uintBitsToFloat(CHROMA_OVERLAY_DEPTH - 1u - level);
}

bool chromaFirstPersonDepth(float depth) {
    uint bits = floatBitsToUint(depth);
    return bits >= CHROMA_OVERLAY_DEPTH - CHROMA_HAND_DEPTH_LEVELS && bits < CHROMA_OVERLAY_DEPTH;
}

float chromaFirstPersonEyeDepth(float tag) {
    return 0.05 + float(CHROMA_OVERLAY_DEPTH - 1u - floatBitsToUint(tag)) * 0.125;
}
#endif
