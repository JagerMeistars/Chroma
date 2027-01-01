#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
#include <chroma:auto_read.glsl>
uniform sampler2D InDepthSampler;
layout(location=0) flat out int dataStart;
uniform sampler2D MatDecSampler;
#include <chroma:clear_depth.glsl>
void main() {
    dataStart = 0;
    gl_Position = vec4(2.,2.,2.,1.);
#if CHROMA_SHADOWS_ENABLED
    if (!chromaMdValid(MatDecSampler,0)) return;
    ivec2 size = textureSize(InDepthSampler,0);
    dataStart = size.y - 4 - 3 * (int(chromaMdBits(MatDecSampler,43)) / chromaAutoColumns(size));
    ivec2 extent = (size + CHROMA_CLEAR_TILE-1) / CHROMA_CLEAR_TILE;
    vec2 uv = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    gl_Position = vec4(uv * vec2(extent) * (2.0 / float(CHROMA_CLEAR_SIDE)) - 1.0, uv.x, 1.);
#endif
}
