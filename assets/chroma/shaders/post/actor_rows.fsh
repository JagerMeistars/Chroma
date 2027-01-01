#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:shadow_config.glsl>
#include <chroma:clear_depth.glsl>
uniform sampler2D ClearanceSampler;
uniform sampler2D InDepthSampler;
layout(location=0) out vec4 fragColor;

void main() {
    ivec2 size = min(textureSize(InDepthSampler,0)/CHROMA_CLEAR_TILE,ivec2(CHROMA_CLEAR_SIDE));
    int row = int(gl_FragCoord.y);
    fragColor = vec4(0.0);
#if CHROMA_ENTITY_SHADOWS == 3 && CHROMA_TRANSPARENT_DEPTH_MASK
    if (row >= size.y) return;
    int lo = size.x, hi = 0;
    vec2 z = vec2(0,1);
    for (int x=0;x<size.x;++x) {
        uint tile = packUnorm4x8(texelFetch(ClearanceSampler,ivec2(x,row),0));
        if ((tile & 0x40000000u)==0u) continue;
        vec2 depths = unpackHalf2x16(tile & 0x3fffffffu);
        lo = min(lo,x);
        hi = x+1;
        z = vec2(max(z.x,depths.x),min(z.y,depths.y));
    }
    if (hi==0) return;
    fragColor = unpackUnorm4x8(gl_FragCoord.x<1.0 ? uint(lo)|(uint(hi)<<16u) : packHalf2x16(z));
#endif
}
