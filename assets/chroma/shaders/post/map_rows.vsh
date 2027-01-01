#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
uniform sampler2D MatDecSampler;
void main() {
    gl_Position = vec4(2.0,2.0,2.0,1.0);
#if CHROMA_SHADOWS_ENABLED
    int count=min(int(chromaMdBits(MatDecSampler,42)),CHROMA_LAMPS);
    if (count<1 || !chromaMdValid(MatDecSampler,0)) return;
    vec2 uv=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
    int n=chromaMapCapacity(count);
    int columns=count<=CHROMA_HIGH_UP_TO ? 8 : 16;
    float rows=float((count+columns-1)/columns);
    gl_Position=vec4(uv.x*2.0-1.0,uv.y*(rows*float(n+2)/264.0)-1.0,uv.y,1.0);
#endif
}
