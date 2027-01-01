#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
#include <chroma:light_bounds.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D SceneSampler;
layout(location = 1) flat in int cameraValid;
layout(location = 6) flat in mat4 cameraProj;
layout(location = 0) out vec4 fragColor;

#include <chroma:auto_read.glsl>
uniform sampler2D InDepthSampler;
uniform sampler2D CatalogSampler;
layout(location = 2) flat in mat4 cameraInvProj;
layout(location = 11) flat in int autoLastAddress;
layout(location = 15) flat in vec3 cameraRayOrigin;
vec3 reconstructEyePosAt(vec2 uv, float d, mat4 invProj) {
    // Minecraft 26.4.1 uses reversed depth with zero-to-one clip coordinates.
    float ndcZ = d;
    vec4 clip = vec4(uv * 2.0 - 1.0, ndcZ, 1.0);
    vec4 eye  = invProj * clip;
    return eye.xyz / eye.w;
}

int chromaSceneCleanY(ivec2 ipx, ivec2 frameSize) {
    if (ipx.y < frameSize.y - 4 - 3*(autoLastAddress/chromaAutoColumns(frameSize))) return -1;
    int cleanY = -1;
    if (chromaAutoHeaderPixel(ipx, frameSize)) cleanY = frameSize.y - 2;
    else {
        int address = chromaRawAddressAtPixel(ipx, frameSize);
        if (address >= 0 && address <= autoLastAddress && chromaCatalogHas(CatalogSampler, address))
            cleanY = chromaAutoOrigin(address, frameSize).y - 1;
    }
    return cleanY;
}

float chromaGlowFactor(vec3 light,float lightRadius) {
#if CHROMA_GLOW_ENABLED
    float radius=min(lightRadius,max(0.0,CHROMA_GLOW_RADIUS));
    if (radius<=0.0)return 0.0;
    vec3 relativeLight=light-cameraRayOrigin;
    float cameraDistance=length(relativeLight);
    float cameraFade=smoothstep(radius,radius*2.0,cameraDistance);
    if(cameraFade<=0.0)return 0.0;
    // Checking only each halo pixel would leave glow around a wall edge even
    // when the source itself is hidden. Require a visible source centre too.
    vec4 clip = cameraProj * vec4(light, 1.0);
    if (clip.w <= 0.0001) return 0.0;
    vec2 centreUV = clip.xy / clip.w * 0.5 + 0.5;
    if (any(lessThan(centreUV, vec2(0.0))) || any(greaterThanEqual(centreUV, vec2(1.0)))) return 0.0;
    ivec2 size = textureSize(InDepthSampler, 0);
    // Offscreen centre occlusion is unknown; fade at the border before culling.
    vec2 edgePixels = min(centreUV, vec2(1.0) - centreUV) * vec2(size);
    float edgeFade = smoothstep(0.0, 4.0, min(edgePixels.x, edgePixels.y));
    ivec2 pixel = ivec2(centreUV * vec2(size));
    int cleanY = chromaSceneCleanY(pixel, size);
    if (cleanY >= 0) pixel.y = cleanY;
    float depth = texelFetch(InDepthSampler, pixel, 0).r;
    // HUD/translucency uses this sentinel: its opaque background depth is lost.
    // Fail closed instead of drawing glow through an unknown wall.
    if (depth >= 0.999999) return 0.0;
    if (depth > 0.000001) {
        vec2 sampleUV = (vec2(pixel) + 0.5) / vec2(size);
        vec3 occluder = reconstructEyePosAt(sampleUV, depth, cameraInvProj);
        float occluderDistance = dot(occluder - cameraRayOrigin, relativeLight / cameraDistance);
        if (occluderDistance + 0.002 < cameraDistance) return 0.0;
    }
    return max(0.0,CHROMA_GLOW_STRENGTH)*cameraFade*edgeFade;
#else
    return 0.0;
#endif
}
layout(location = 12) flat in mat3 cameraInvRot;
void main() {
    fragColor = vec4(0.0);
    int k = int(gl_FragCoord.x);
    if (cameraValid == 0 || k >= CHROMA_LAMPS || !chromaMdLampOn(MatDecSampler, k)) return;
    float radius = max(chromaMdLampRadiusOf(MatDecSampler, k) * CHROMA_RADIUS_GAIN, 0.001);
    if(gl_FragCoord.y>=2.0) {
        int shape=chromaMdLampShapeOf(MatDecSampler,k);
        if(shape>=1 && shape<=3) {
            vec3 axis=-normalize(cameraInvRot*chromaMdLampFacingOf(MatDecSampler,k));
            float outer=shape==1?SPOT_NARROW_COS_OUTER:(shape==2?SPOT_COS_OUTER:SPOT_WIDE_COS_OUTER);
            // Pad beyond the actual cone to cover both octahedral neighbours,
            // the whole disk of the penumbra filter and byte rounding.
            float footprint=acos(clamp(outer,-1.0,1.0))+0.20+atan(clamp(2.0*CHROMA_LITE_RADIUS,0.0,1.0));
            if(footprint<3.1)fragColor=vec4(axis,cos(footprint))*0.5+0.5;
        }
        return;
    }
    if(gl_FragCoord.y>=1.0) {
        float factor=chromaGlowFactor(chromaMdLampEyeOf(MatDecSampler,k),radius);
        fragColor=unpackUnorm4x8(floatBitsToUint(factor));
        return;
    }
#if CHROMA_SHADOW_PIXELATE
    radius += 1.25 / float(max(CHROMA_SHADOW_PIXELS_PER_BLOCK, 1));
#endif
    vec3 centre = chromaMdLampEyeOf(MatDecSampler, k);
    vec2 boundsMin = vec2(1.0e30), boundsMax = vec2(-1.0e30);
    bool full = false;
    for (int corner = 0; corner < 8; ++corner) {
        vec3 side = vec3((corner & 1) != 0 ? 1.0 : -1.0,
                         (corner & 2) != 0 ? 1.0 : -1.0,
                         (corner & 4) != 0 ? 1.0 : -1.0);
        vec4 clip = cameraProj * vec4(centre + side * radius, 1.0);
        if (clip.w <= 0.0001) { full = true; break; }
        vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
        boundsMin = min(boundsMin, uv); boundsMax = max(boundsMax, uv);
    }
    ivec2 first = ivec2(0), last = CHROMA_TILE_DIMS - 1;
    if (!full) {
        vec2 grid = vec2(CHROMA_TILE_DIMS);
        vec2 margin = 2.0 / vec2(textureSize(SceneSampler, 0));
        // Binary searches use exactly the old tile-edge expressions, avoiding
        // ceil/floor rounding differences at touching light boundaries.
        ivec2 low = ivec2(0), high = CHROMA_TILE_DIMS;
        for (int i = 0; i < 8; ++i) {
            ivec2 mid = (low + high) / 2;
            vec2 edge = vec2(mid) / grid - margin + 1.0 / grid + 2.0 * margin;
            bvec2 before = bvec2(low.x < high.x && edge.x < boundsMin.x, low.y < high.y && edge.y < boundsMin.y);
            low = mix(low, mid + 1, before); high = mix(mid, high, before);
        }
        first = low;
        low = ivec2(0); high = CHROMA_TILE_DIMS;
        for (int i = 0; i < 8; ++i) {
            ivec2 mid = (low + high) / 2;
            vec2 edge = vec2(mid) / grid - margin;
            bvec2 inside = bvec2(low.x < high.x && edge.x <= boundsMax.x, low.y < high.y && edge.y <= boundsMax.y);
            low = mix(low, mid + 1, inside); high = mix(mid, high, inside);
        }
        last = min(low - 1, CHROMA_TILE_DIMS - 1);
        if (any(greaterThan(first, last))) return;
    }
    uint packed = uint(first.x) | (uint(first.y) << 7u) |
                  (uint(last.x) << 14u) | (uint(last.y) << 21u) | (1u << 28u);
    fragColor = chromaBoundsEncode(packed);
}
