#include <chroma:bits.glsl>

// Reconstruct visible surfaces from depth and add marker lights plus a local
// source glow. The matrix and colour caches supply lamp data.

// Light appearance. Marker scale.x controls radius; scale.y controls intensity.
#define RADIUS_GAIN     CHROMA_RADIUS_GAIN

#include <minecraft:globals.glsl>
#include <chroma:lighting.glsl>
#include <chroma:auto_read.glsl>
#include <chroma:shadow_filter.glsl>
#ifndef CHROMA_ISOLATED_PIXEL
#include <chroma:model_light.glsl>
#endif
#include <chroma:normal_encoding.glsl>
#include <chroma:light_bounds.glsl>
#include <chroma:first_person_depth.glsl>

uniform sampler2D InSampler;
uniform sampler2D InDepthSampler;
uniform sampler2D ColorSampler;
uniform sampler2D MatDecSampler;
uniform sampler2D TileSampler;
uniform sampler2D CatalogSampler;

float chromaDepth(vec2 uv) {
    return texture(InDepthSampler, uv).r;
}

layout(location = 0) in vec2 texCoord;
layout(location = 1) flat in int cameraValid;
layout(location = 2) flat in mat4 cameraInvProj;
layout(location = 6) flat in mat4 cameraProj;
layout(location = 10) flat in vec3 cameraDown;
layout(location = 11) flat in int autoLastAddress;
layout(location = 12) flat in mat3 cameraInvRot;
layout(location = 15) flat in vec3 cameraRayOrigin;
layout(location = 0) out vec4 fragColor;

vec3 aces(vec3 x) {
    return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 chromaLitColor(vec3 albedo, vec3 radiance, float reachLum) {
    float radLum = dot(radiance, vec3(0.2125, 0.7154, 0.0721));
    if (!(radLum > 1e-4) || isinf(radLum)) return albedo;
    vec3 hueDir = radiance / radLum;
    float reach = clamp(reachLum,0.0,1.0);
    vec3 color = albedo * (1.0 + hueDir * LOOK_CORE);
#if ENABLE_ACES
    vec3 perCh = aces(color);
    float lumIn = dot(color, vec3(0.2125, 0.7154, 0.0721));
    float lumOut = aces(vec3(lumIn)).r;
    vec3 hue = color * (lumOut / max(lumIn, 1e-4));
    color = mix(perCh, hue, TONE_SAT);
#endif
    return mix(albedo, color, reach);
}

vec3 chromaFirstPersonColor(vec3 albedo, vec2 uv, ivec2 frameSize, float depthTag) {
    // The hand uses a separate projection, around 70 degrees in ordinary
    // first-person view. Approximate a small eye-space receiver instead of
    // treating quantized HUD depth as terrain depth or tracing terrain shadows.
    float eyeDepth = chromaFirstPersonEyeDepth(depthTag);
    float aspect = float(frameSize.x) / float(max(frameSize.y, 1));
    vec2 eyeOffset = (uv * 2.0 - 1.0) * vec2(aspect, 1.0) * (0.7002075 * eyeDepth);
    vec3 receiver = vec3(eyeOffset, -eyeDepth);
    vec3 towardEye = normalize(-receiver);
    vec3 radiance = vec3(0.0);
    float reachLum = 0.0;
    int lamps = min(int(chromaMdBits(MatDecSampler, 42)), CHROMA_LAMPS);
    // The hand has its own projection, so world screen tiles do not apply.
    // Both projections share eye Z. Row 144 contains conservative one-block
    // depth intervals, independent of screen position and source type.
    // Keep the same ascending lamp order and the exact per-pixel tests.
    int band = int(clamp(eyeDepth, 0.0, 127.0));
    for (int bank = 0; bank * 32 < lamps; ++bank) {
        uint candidates = packUnorm4x8(texelFetch(TileSampler, ivec2(band * 4 + bank, 144), 0));
        while (candidates != 0u) {
            int k = bank * 32 + findLSB(candidates);
            candidates &= candidates - 1u;
            vec3 toLight = chromaMdLampEyeOf(MatDecSampler, k) - receiver;
            float distanceToLight = length(toLight);
            float radius = max(chromaMdLampRadiusOf(MatDecSampler, k) * RADIUS_GAIN, 0.001);
            if (distanceToLight >= radius) continue;
            vec3 direction = toLight / max(distanceToLight, 0.0001);
            float falloff = 1.0 - smoothstep(FALLOFF_CORE, 1.0, distanceToLight / radius);
            int shape = chromaMdLampShapeOf(MatDecSampler, k);
            if (shape >= 1 && shape <= 3) {
                float inner = SPOT_COS_INNER, outer = SPOT_COS_OUTER;
                if (shape == 1) { inner = SPOT_NARROW_COS_INNER; outer = SPOT_NARROW_COS_OUTER; }
                if (shape == 3) { inner = SPOT_WIDE_COS_INNER; outer = SPOT_WIDE_COS_OUTER; }
                vec3 axis = normalize(chromaMdLampFacingOf(MatDecSampler, k));
                falloff *= smoothstep(outer, inner, dot(direction, axis));
            } else if (shape == 4) {
                falloff *= smoothstep(0.0, DOME_EDGE, dot(-direction, cameraDown));
            }
            float response = 0.5 + 0.5 * max(dot(towardEye, direction), 0.0);
            float scale = LIGHT_STRENGTH * response * falloff
                        * max(chromaMdRenderIntensity(MatDecSampler, k) * INTENSITY_GAIN, 0.0);
            vec3 lampColor = texelFetch(ColorSampler, ivec2(k, 0), 0).rgb;
            radiance += lampColor * scale;
            reachLum += min(dot(lampColor, vec3(0.2125, 0.7154, 0.0721)) * scale, LOOK_FULL_LUM);
        }
    }
    return chromaLitColor(albedo, radiance, smoothstep(0.0,LOOK_FULL_LUM,reachLum));
}

vec3 reconstructEyePosAt(vec2 uv, float d, mat4 invProj) {
    // Minecraft 26.4.1 uses reversed depth with zero-to-one clip coordinates.
    float ndcZ = d;
    vec4 clip = vec4(uv * 2.0 - 1.0, ndcZ, 1.0);
    vec4 eye  = invProj * clip;
    return eye.xyz / eye.w;
}

#include <chroma:entity_shadow.glsl>

// Ignore reserved transport pixels when looking up scene colour or occlusion.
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

// Ignore sky and overlay depths when choosing a depth derivative. A thin
// silhouette can lack both neighbors on one axis; keep that tangent at
// the receiver depth instead of projecting the cleared sky to infinity.
vec3 chromaReceiverTangent(vec2 uv, vec2 stepUV, float depth, vec3 position) {
    float before = chromaDepth(uv - stepUV);
    float after = chromaDepth(uv + stepUV);
    float beforeGap = before > 0.000001 && before < 0.999999 ? abs(before - depth) : 2.0;
    float afterGap = after > 0.000001 && after < 0.999999 ? abs(after - depth) : 2.0;
    if (beforeGap < 2.0 && beforeGap <= afterGap)
        return position - reconstructEyePosAt(uv - stepUV, before, cameraInvProj);
    float tangentDepth = afterGap < 2.0 ? after : depth;
    return reconstructEyePosAt(uv + stepUV, tangentDepth, cameraInvProj) - position;
}

// Camera matrices are decoded once per screen-triangle vertex. Each shaded
// pixel visits only the sources in its tile.

#include <chroma:light_grid.glsl>

uint chromaClusterMask(ivec2 tile, int bank, int band, int total) {
    if (bank*32 >= total) return 0u;
    uint world = packUnorm4x8(texelFetch(TileSampler, ivec2(tile.x + bank, tile.y), 0));
    uint rangeBits = packUnorm4x8(texelFetch(TileSampler, ivec2(band*4 + bank, 144), 0));
    return (world & rangeBits);
}

vec4 chromaEvaluate(vec2 suv,float d,ivec2 frameSize) {
    vec3 fragPos = reconstructEyePosAt(suv, d, cameraInvProj);
    ivec2 tilePixel = clamp(ivec2(suv*vec2(CHROMA_TILE_DIMS)),ivec2(0),CHROMA_TILE_DIMS-1);
    tilePixel.x *= 4;
    int band = int(clamp(-fragPos.z,0.0,127.0));
    int total = int(chromaMdBits(MatDecSampler,42));
    uint mask0 = chromaClusterMask(tilePixel,0,band,total);
    uint mask1 = chromaClusterMask(tilePixel,1,band,total);
    uint mask2 = chromaClusterMask(tilePixel,2,band,total);
    uint mask3 = chromaClusterMask(tilePixel,3,band,total);
    if ((mask0 | mask1 | mask2 | mask3) == 0u) {
        return vec4(0.0);
    }

    vec3 viewRay = normalize(reconstructEyePosAt(suv, 0.5, cameraInvProj) - cameraRayOrigin);
    vec3 normal = vec3(0.0);
    {
        vec2 tpx = 1.0 / vec2(textureSize(InDepthSampler, 0));
        vec3 dx = chromaReceiverTangent(suv, vec2(tpx.x, 0.0), d, fragPos);
        vec3 dy = chromaReceiverTangent(suv, vec2(0.0, tpx.y), d, fragPos);
        vec3 crossed = cross(dx, dy);
        float normalLength2 = dot(crossed, crossed);
        normal = normalLength2 > 0.0 && !isinf(normalLength2)
            ? normalize(crossed) : -viewRay;
        if (dot(normal, fragPos) > 0.0) normal = -normal;
    }
    vec3 radiance = vec3(0.0);
    float reachLum = 0.0;
    vec3 worldReceiver = cameraInvRot * fragPos;
    vec3 worldNormal = cameraInvRot * normal;
    float material = texelFetch(InSampler,ivec2(suv * vec2(frameSize)),0).a;
    vec3 mappedWorldNormal = chromaDecodeMaterialNormal(material,worldNormal);
    // Moving bodies are not attached to the 1/16 block grid. Their receivers
    // use the current surface and the world depth behind the silhouette.
    bool model = false;
#if CHROMA_ENTITY_SHADOWS == 3 && CHROMA_TRANSPARENT_DEPTH_MASK
    model = chromaEntityShadowTag(material);
#endif
    if (!model) worldReceiver = chromaShadowReceiver(worldReceiver, worldNormal);
#if CHROMA_SHADOWS_ENABLED && CHROMA_ENTITY_SHADOWS == 2 && CHROMA_TRANSPARENT_DEPTH_MASK
    vec3 lightReceiver = transpose(cameraInvRot) * worldReceiver;
    bool entityReceiver = chromaEntityShadowTag(texelFetch(InSampler,ivec2(suv*vec2(frameSize)),0).a);
#endif
    while ((mask0 | mask1 | mask2 | mask3) != 0u) {
        int bank = mask0 != 0u ? 0 : (mask1 != 0u ? 1 : (mask2 != 0u ? 2 : 3));
        uint activeMask = bank == 0 ? mask0 : (bank == 1 ? mask1 : (bank == 2 ? mask2 : mask3));
        int k = findLSB(activeMask) + bank * 32;
        if (bank == 0) mask0 &= mask0 - 1u;
        else if (bank == 1) mask1 &= mask1 - 1u;
        else if (bank == 2) mask2 &= mask2 - 1u;
        else mask3 &= mask3 - 1u;
        vec3 lPos=chromaMapPosition(MatDecSampler,k);
        vec3 toL=lPos-worldReceiver;
        float lRad=max(chromaMdLampRadiusOf(MatDecSampler,k)*RADIUS_GAIN,0.001);
        float d2=dot(toL,toL);
        if(d2>=lRad*lRad || dot(worldNormal,toL)<=0.0) continue;
        float dist=sqrt(d2);
        vec3 L=toL/max(dist,0.0001);
        float fall=1.0-smoothstep(FALLOFF_CORE,1.0,dist/lRad);
        int lShape=chromaMdLampShapeOf(MatDecSampler,k);
        if(lShape>=1 && lShape<=3) {
            float cosIn=SPOT_COS_INNER,cosOut=SPOT_COS_OUTER;
            if(lShape==1) {cosIn=SPOT_NARROW_COS_INNER;cosOut=SPOT_NARROW_COS_OUTER;}
            if(lShape==3) {cosIn=SPOT_WIDE_COS_INNER;cosOut=SPOT_WIDE_COS_OUTER;}
            fall*=smoothstep(cosOut,cosIn,dot(L,cameraInvRot*normalize(chromaMdLampFacingOf(MatDecSampler,k))));
        } else if(lShape==4) {
            fall*=smoothstep(0.0,DOME_EDGE,L.y);
        }
        float unshadowedWeight=LIGHT_STRENGTH*max(dot(mappedWorldNormal,L),0.0)*fall;
        float visibility=1.0;
#if CHROMA_SHADOWS_ENABLED
        if(unshadowedWeight>0.0001) {
#ifndef CHROMA_ISOLATED_PIXEL
            if(model) visibility=chromaModelShadow(k,worldReceiver-lPos,lRad,total);
            else
#endif
            visibility=chromaShadow(k,worldReceiver,worldNormal,lPos,lRad,total,model);
#if CHROMA_ENTITY_SHADOWS == 2 && CHROMA_TRANSPARENT_DEPTH_MASK
            if(visibility>0.0&&!entityReceiver)
                visibility*=chromaEntityShadow(lightReceiver,normal,chromaMdLampEyeOf(MatDecSampler,k),frameSize);
#endif
        }
#endif
        float surfaceWeight=unshadowedWeight*visibility;
        if (surfaceWeight == 0.0) continue;
        float lInt = max(chromaMdRenderIntensity(MatDecSampler, k) * INTENSITY_GAIN, 0.0);
        vec3 lCol = texelFetch(ColorSampler, ivec2(k, 0), 0).rgb;

        radiance += lCol * (lInt * surfaceWeight);
        // Saturate each lamp's response before applying shadow coverage. A
        // bright lamp's first visible sample must not fill the whole penumbra.
        // RGB still uses actual shadowed energy; fully lit output is unchanged,
        // and a blocked lamp contributes nothing to another lamp's response.
        float unshadowedLum = dot(lCol, vec3(0.2125, 0.7154, 0.0721)) * lInt * unshadowedWeight;
        reachLum += min(unshadowedLum, LOOK_FULL_LUM) * visibility;
    }

    float lum=dot(radiance,vec3(0.2125,0.7154,0.0721));
    if (!(lum>0.0001)||isinf(lum)) return vec4(0.0);
    float reach=smoothstep(0.0,LOOK_FULL_LUM,reachLum);
    return vec4(radiance*(reach/max(max(radiance.r,radiance.g),radiance.b)),reach);
}
