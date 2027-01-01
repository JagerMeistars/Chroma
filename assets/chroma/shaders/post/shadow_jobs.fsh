#version 450
#extension GL_ARB_separate_shader_objects : require
layout(location=0) out vec4 fragColor;
#include <minecraft:globals.glsl>
#include <chroma:voxel_space.glsl>
uniform sampler2D FlagsSampler;
uniform sampler2D CurrentSampler;
uniform sampler2D PriorSampler;
uniform sampler2D WindowSampler;
uint previous(int i) {
    return packUnorm4x8(texelFetch(WindowSampler,ivec2(i,0),0));
}
void main() {
    int k=int(gl_FragCoord.x);
    fragColor=vec4(1.0);
    // Never reuse a high-resolution/culled tile, an invalid frame, or
    // data from another window. Position and radius must match bit for bit.
    if(previous(0)!=CHROMA_VOX_META_MAGIC ||
       any(notEqual(ivec3(previous(1),previous(2),previous(3)),chromaVoxOrigin())))return;
    if(packUnorm4x8(texelFetch(PriorSampler,ivec2(CHROMA_TRACK_FROM*8-1,0),0))!=1u)return;
    for(int field=0;field<8;++field){
        ivec2 p=ivec2(k*8+field,0);
        if(any(notEqual(texelFetch(CurrentSampler,p,0),texelFetch(PriorSampler,p,0))))return;
    }
    for(int x=0;x<128;++x) if(texelFetch(FlagsSampler,ivec2(x,0),0).r>0.0)return;
    fragColor=vec4(0.0);
}
