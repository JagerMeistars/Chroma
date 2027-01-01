#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
uniform sampler2D MatDecSampler;
void main() {
    if (!chromaMdValid(MatDecSampler,0) && chromaMdBits(MatDecSampler,42)==0u) {
        gl_Position=vec4(2.0,2.0,2.0,1.0);
        return;
    }
    vec2 uv=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
    gl_Position=vec4(uv*2.0-1.0,0.0,1.0);
}
