#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:shadow_config.glsl>
layout(location=0) flat in int dataStart;
uniform sampler2D InDepthSampler;
uniform sampler2D MainColorSampler;
layout(location = 0) out vec4 fragColor;

// A conservative bound for a screen tile, built from this frame only. The
// camera uses reversed depth. Non-world tags can never prove a tile vacant.
#include <chroma:clear_depth.glsl>
void main() {
    ivec2 base = ivec2(gl_FragCoord.xy) * CHROMA_CLEAR_TILE;
    ivec2 size = textureSize(InDepthSampler,0);
    if (base.y+CHROMA_CLEAR_TILE>dataStart || any(greaterThan(base+CHROMA_CLEAR_TILE,size))) {
        fragColor = unpackUnorm4x8(floatBitsToUint(1.0));
        return;
    }
    vec4 closest = vec4(0.0);
    vec2 actorZ = vec2(0,1);
    vec2 texel = 1.0 / vec2(size);
    for (int y=1; y<CHROMA_CLEAR_TILE; y+=2) for (int x=1; x<CHROMA_CLEAR_TILE; x+=2) {
        vec2 uv = vec2(base + ivec2(x,y)) * texel;
        vec4 z = textureGather(InDepthSampler,uv,0);
#if !CHROMA_STATIC_WORLD && (CHROMA_PARTICLE_DEPTH_MASK || (CHROMA_ENTITY_SHADOWS != 1 && CHROMA_TRANSPARENT_DEPTH_MASK))
        vec4 alpha = textureGather(MainColorSampler,uv,3);
#if CHROMA_PARTICLE_DEPTH_MASK
        // Preserve zero-depth sky. Opaque particle silhouettes veto the
        // coarse proof just like the OIT sentinel in the depth buffer.
        vec4 hidden = step(0.000001,z) * (1.0-step(0.5/255.0,alpha));
        z = max(z,hidden);
#endif
#if CHROMA_ENTITY_SHADOWS == 3 && CHROMA_TRANSPARENT_DEPTH_MASK
        bvec4 actor = chromaEntityShadowTag(alpha);
        if (any(actor)) {
            vec4 d = mix(vec4(0.0),z,actor);
            d = mix(d,vec4(0.0),greaterThanEqual(d,vec4(.999999)));
            actorZ.x = max(actorZ.x,max(max(d.x,d.y),max(d.z,d.w)));
            d = mix(d,vec4(1.0),lessThanEqual(d,vec4(.000001)));
            actorZ.y = min(actorZ.y,min(min(d.x,d.y),min(d.z,d.w)));
            z = mix(z,vec4(1.0),actor);
        }
#elif CHROMA_ENTITY_SHADOWS != 1 && CHROMA_TRANSPARENT_DEPTH_MASK
        z = mix(z, vec4(1.0), chromaEntityShadowTag(alpha));
#endif
#endif
        closest = max(closest,z);
    }
    // Both positive depth halves are < 1.0. Bit 30 is free. Setting
    // it yields a finite float >= 2, so the vacancy test stays conservative.
    if (actorZ.y<1.0) {
        fragColor=unpackUnorm4x8(packHalf2x16(actorZ)|0x40000000u);
        return;
    }
    float depth = max(max(closest.r,closest.g),max(closest.b,closest.a));
    fragColor = unpackUnorm4x8(floatBitsToUint(depth));
}
