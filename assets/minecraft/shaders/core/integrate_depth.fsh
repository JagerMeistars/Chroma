#version 330
#extension GL_ARB_separate_shader_objects : require
#include <chroma:first_person_depth.glsl>

uniform sampler2D InSampler;

layout(location = 0) in vec2 texCoord;

void main() {
    float depth = texelFetch(InSampler, ivec2(gl_FragCoord.xy), 0).r;

    if (depth == 0.0) {
        discard;
    }

    // Keep all covered 3D overlays outside world evidence while retaining a
    // coarse distance for first-person illumination. Empty pixels keep world depth.
    gl_FragDepth = chromaIntegrateFirstPersonDepth(depth);
}
