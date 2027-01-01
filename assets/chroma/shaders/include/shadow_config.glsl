#ifndef CHROMA_SHADOW_CONFIG
#define CHROMA_SHADOW_CONFIG
#include <chroma:settings.glsl>
// Dynamic shadows. Atlas dimensions and vertex bounds are paired in this build.
#if CHROMA_SHADOWS_ENABLED != 0 && CHROMA_SHADOWS_ENABLED != 1
#error CHROMA_SHADOWS_ENABLED must be 0 or 1
#endif
#if CHROMA_LIGHT_SCALE < 1 || CHROMA_LIGHT_SCALE > 4
#error CHROMA_LIGHT_SCALE must be between 1 and 4
#endif
#if CHROMA_LIGHT_SCALE_Y < 1 || CHROMA_LIGHT_SCALE_Y > 5
#error CHROMA_LIGHT_SCALE_Y must be between 1 and 5
#endif
#if CHROMA_FEW_STRIDE < 1 || CHROMA_FEW_STRIDE > 5 || CHROMA_MID_STRIDE < 1 || CHROMA_MID_STRIDE > 5
#error Invalid lighting stride
#endif
#if CHROMA_FEW_MAX < 0 || CHROMA_DETAIL_MAX < CHROMA_FEW_MAX || CHROMA_DETAIL_MAX > 128
#error Invalid lighting thresholds
#endif
#if CHROMA_NATIVE_UP_TO < 0 || CHROMA_NATIVE_UP_TO > 128
#error CHROMA_NATIVE_UP_TO must be between 0 and 128
#endif
#if CHROMA_LITE_TAPS < 1 || CHROMA_LITE_TAPS > 16
#error CHROMA_LITE_TAPS must be between 1 and 16
#endif
#if CHROMA_LITE_LIMIT < 2 || CHROMA_LITE_LIMIT > 256
#error CHROMA_LITE_LIMIT must be between 2 and 256
#endif
#if CHROMA_DENSE_SCALE < 1 || CHROMA_DENSE_SCALE > 5
#error CHROMA_DENSE_SCALE must be between 1 and 5
#endif
#if CHROMA_DENSE_FROM < 1 || CHROMA_DENSE_FROM > 129
#error CHROMA_DENSE_FROM must be between 1 and 129
#endif
#if CHROMA_HIGH_UP_TO < 0 || CHROMA_HIGH_UP_TO > 32
#error CHROMA_HIGH_UP_TO must be between 0 and 32
#endif
#if CHROMA_HIGH_RES < 64 || CHROMA_HIGH_RES > 128 || (CHROMA_HIGH_RES % 2) != 0
#error CHROMA_HIGH_RES must be an even integer from 64 to 128
#endif
// This threshold must exceed the maximum number of high-resolution tiles.
#define CHROMA_TRACK_FROM 33
#if CHROMA_TRACK_FROM < 33 || CHROMA_TRACK_FROM > 128
#error CHROMA_TRACK_FROM must be between 33 and 128
#endif
#define CHROMA_SHADOW_MAP_SIZE 64
// Storage pitch only depends on the count tier. Reusing an unchanged tile
// remains safe because an emitter's radius participates in its history key.
int chromaMapCapacity(int count) {
    return count <= CHROMA_HIGH_UP_TO ? CHROMA_HIGH_RES : CHROMA_SHADOW_MAP_SIZE;
}
int chromaRadialTile(int count, float radius, int capacity) {
    if (count < CHROMA_TRACK_FROM) return capacity;
    float evenSide = 2.0 * ceil(radius * (0.5 * CHROMA_RAYS_PER_BLOCK));
    return int(clamp(evenSide, 24.0, float(capacity)));
}
#define CHROMA_SHADOW_SAMPLES 4
#define CHROMA_ADAPTIVE_SHADOWS 0
#define CHROMA_SHADOW_REFRESH_FRAMES 1
// Backend constants: changing these requires matching core/atlas support.
#define CHROMA_STATIC_WORLD 0
// OIT particle and transparent-depth exclusion protocol.
#define CHROMA_PARTICLE_DEPTH_MASK 1
#define CHROMA_TRANSPARENT_DEPTH_MASK 1
// 3: composite current-frame opaque model silhouettes into lamp maps.
#define CHROMA_ENTITY_SHADOWS 3
// First-person arms and held items can use classic alpha blending even
// with OIT enabled. Use the closest RGBA8 code to opaque that is still
// distinct from ordinary surfaces (255), particles (0) and normals (2..226).
const float CHROMA_MODEL_ALPHA = 254.0 / 255.0;
bool chromaEntityShadowTag(float alpha) {
    return abs(alpha - CHROMA_MODEL_ALPHA) < 0.5 / 255.0;
}
bvec4 chromaEntityShadowTag(vec4 alpha) {
    return lessThan(abs(alpha - CHROMA_MODEL_ALPHA), vec4(0.5 / 255.0));
}
#define CHROMA_ENTITY_SHADOW_DISTANCE 4.0
#define CHROMA_ENTITY_SHADOW_STEPS 24
#define CHROMA_SHADOW_STEPS 768
#define CHROMA_SHADOW_DEBUG 0
#endif
