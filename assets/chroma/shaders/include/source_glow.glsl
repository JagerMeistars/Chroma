#ifndef CHROMA_SOURCE_GLOW
#define CHROMA_SOURCE_GLOW
#include <chroma:settings.glsl>

float chromaSourceGlow(vec3 light, float lightRadius, vec3 viewRay, float sceneDistance, int lamp) {
#if !CHROMA_GLOW_ENABLED
    return 0.0;
#else
    float radius = min(lightRadius, max(CHROMA_GLOW_RADIUS, 0.0));
    vec3 relativeLight = light - cameraRayOrigin;
    float alongRay = dot(relativeLight, viewRay);
    // Keep the halo behind foreground geometry and outside the camera itself.
    if (radius <= 0.0 || alongRay <= 0.0 || sceneDistance + 0.002 < alongRay) return 0.0;
    vec3 perpendicular = relativeLight - viewRay * alongRay;
    float r2 = dot(perpendicular, perpendicular) / (radius * radius);
    if (r2 >= 1.0) return 0.0;

    // Compact support: no contribution outside the small source radius.
    float falloff = 1.0 - r2;
    falloff = falloff * falloff * falloff;
    // Scale the soft transition around its current midpoint. At softness 1.0
    // the delta is exactly zero, preserving the approved edge and brightness.
    float edgeDelta = 0.225344162 * (clamp(CHROMA_GLOW_SOFTNESS, 0.01, 2.0) - 1.0);
    falloff = smoothstep(0.268882764 - edgeDelta, 0.719571088 + edgeDelta, falloff);
    return uintBitsToFloat(packUnorm4x8(texelFetch(LightBoundsSampler,ivec2(lamp,1),0)))*falloff;
#endif
}
#endif
