#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
uniform sampler2D MatDecSampler;
void main() {
    gl_Position=vec4(2.0,2.0,2.0,1.0);
#if CHROMA_SHADOWS_ENABLED
    if(!chromaMdValid(MatDecSampler,0) || int(chromaMdBits(MatDecSampler,42))<CHROMA_TRACK_FROM)return;
    vec2 uv=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
    gl_Position=vec4(uv*2.0-1.0,0.0,1.0);
#endif
}
