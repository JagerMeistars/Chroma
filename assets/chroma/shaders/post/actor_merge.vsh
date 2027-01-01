#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
#include <chroma:clear_depth.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D RowsSampler;
uniform sampler2D InDepthSampler;
layout(location=0) flat out mat4 clipFromWorld;
layout(location=4) flat out vec4 clipBounds;
layout(location=5) flat out vec2 viewRange;
layout(location=6) flat out vec2 depthParams;

void main() {
    gl_Position = vec4(2.0,2.0,2.0,1.0);
    clipFromWorld=mat4(1.0);
    clipBounds=vec4(0.0);
    viewRange=vec2(0.0);
    depthParams=vec2(1.0,0.0);
#if CHROMA_SHADOWS_ENABLED
    int count=min(int(chromaMdBits(MatDecSampler,42)),CHROMA_LAMPS);
    if (count<1 || !chromaMdValid(MatDecSampler,0)) return;
    vec2 uv=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
    int n=chromaMapCapacity(count);
    int columns=count<=CHROMA_HIGH_UP_TO ? 8 : 16;
    float rows=float((count+columns-1)/columns);
    gl_Position=vec4(uv.x*2.0-1.0,uv.y*(rows*float(n+2)/264.0)-1.0,uv.y,1.0);

    ivec2 frame=textureSize(InDepthSampler,0);
    int endRow=min(frame.y/CHROMA_CLEAR_TILE,CHROMA_CLEAR_SIDE);
    ivec2 low=ivec2(CHROMA_CLEAR_SIDE),high=ivec2(0);
    vec2 z=vec2(0,1);
    for(int y=0;y<endRow;++y) {
        uint row=packUnorm4x8(texelFetch(RowsSampler,ivec2(0,y),0));
        if(row==0u)continue;
        low=min(low,ivec2(int(row&65535u),y));
        high=max(high,ivec2(int(row>>16u),y+1));
        vec2 q=unpackHalf2x16(packUnorm4x8(texelFetch(RowsSampler,ivec2(1,y),0)));
        z=vec2(max(z.x,q.x),min(z.y,q.y));
    }
    if(high.x==0)return;
    mat4 proj;
    for(int i=0;i<16;i++)proj[i/4][i%4]=chromaMdFloat(MatDecSampler,1+i);
    vec3 za=vec3(proj[0].z,proj[1].z,proj[2].z);
    vec3 wa=vec3(proj[0].w,proj[1].w,proj[2].w);
    float bias=-dot(za,wa)/max(dot(wa,wa),1.e-8);
    float nearTerm=proj[3].z+bias*proj[3].w;
    if(nearTerm<=0.0 || any(greaterThan(abs(za+bias*wa),vec3(1.e-6))))return;
    clipFromWorld=proj*mat4(chromaMdRot(MatDecSampler,0));
    clipBounds=vec4(low,high)*(2.0*float(CHROMA_CLEAR_TILE))/vec4(frame,frame)-1.0;
    depthParams=vec2(1.0/nearTerm,bias/nearTerm);
    viewRange=nearTerm/max(z+bias,vec2(1.e-7))*vec2(.998,1.002)+vec2(-.02,.26);
    viewRange.x=max(nearTerm*.5,viewRange.x);
#endif
}
