#version 450
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>
#include <chroma:lighting.glsl>
#include <chroma:voxel_space.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D MetaSampler;
layout(location = 0) flat out int cameraValid;
layout(location = 1) flat out mat4 cameraProj;
layout(location = 5) flat out mat4 cameraInvProj;
layout(location = 9) flat out mat3 cameraRot;
layout(location = 12) flat out int historyValid;
layout(location = 13) flat out ivec3 previousOrigin;
layout(location = 14) flat out uint frame;
layout(location = 15) flat out vec3 voxelFrustumExtent;
layout(location=16) flat out int lastPacket;
void main() {
    lastPacket=int(chromaMdBits(MatDecSampler,43));
#if !CHROMA_SHADOWS_ENABLED
    // Skip the large cache targets before rasterization when shadows are off.
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    return;
#endif
    vec2 uv = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0);
    // Decode draw-constant camera state once per vertex of the phase strip.
    cameraValid = chromaMdValid(MatDecSampler, 0) ? 1 : 0;
    if (cameraValid == 0) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }

    cameraProj = mat4(0.0);
    cameraInvProj = mat4(0.0);
    cameraRot = mat3(1.0);
    voxelFrustumExtent = vec3(1e20);
    if (cameraValid != 0) {
        for (int i = 0; i < 16; ++i)
            cameraProj[i / 4][i % 4] = chromaMdFloat(MatDecSampler, 1 + i);
        cameraInvProj = chromaMdInvProj(MatDecSampler, 0);
        cameraRot = chromaMdRot(MatDecSampler, 0);

        // A sphere enclosing the cell inflated to twice its normal width.
        // Transform the homogeneous clip-plane normals to world space so the
        // support distances follow projection and rotation, including bobbing.
        mat3 inverseRotation = transpose(cameraRot);
        vec3 clipX = inverseRotation * vec3(cameraProj[0][0], cameraProj[1][0], cameraProj[2][0]);
        vec3 clipY = inverseRotation * vec3(cameraProj[0][1], cameraProj[1][1], cameraProj[2][1]);
        vec3 clipW = inverseRotation * vec3(cameraProj[0][3], cameraProj[1][3], cameraProj[2][3]);
        // The vacancy rays unproject z=1 and z=.001, then extend forward.
        // Their reprojection stays in the viewport when clip W grows along
        // that ray and the transposed rotation is its inverse.
        vec4 inverseW = vec4(cameraInvProj[0][3], cameraInvProj[1][3],
                             cameraInvProj[2][3], cameraInvProj[3][3]);
        mat3 rotationCheck = cameraRot * inverseRotation - mat3(1.0);
        bool rigid = all(lessThan(abs(rotationCheck[0]), vec3(0.00001)))
                  && all(lessThan(abs(rotationCheck[1]), vec3(0.00001)))
                  && all(lessThan(abs(rotationCheck[2]), vec3(0.00001)));
        if (rigid && inverseW.z > 0.0
                && inverseW.w - abs(inverseW.x) - abs(inverseW.y) + 0.001 * inverseW.z > 0.0) {
            float radius = CHROMA_VOX_CELL * 1.733;
            voxelFrustumExtent = radius * vec3(
                max(length(clipW + clipX), length(clipW - clipX)),
                max(length(clipW + clipY), length(clipW - clipY)),
                length(clipW));
        }
    }
    historyValid = chromaVoxDecode(texelFetch(MetaSampler, ivec2(0,0), 0)) == CHROMA_VOX_META_MAGIC ? 1 : 0;
    for (int i = 0; i < 3; ++i)
        previousOrigin[i] = int(chromaVoxDecode(texelFetch(MetaSampler, ivec2(i+1,0), 0)));
    frame = chromaVoxDecode(texelFetch(MetaSampler, ivec2(4,0), 0));
#if !CHROMA_STATIC_WORLD && CHROMA_VOX_UPDATE_PHASES == 8
    if (historyValid != 0 && all(equal(chromaVoxOrigin(), previousOrigin))) {
        float phase = float(frame & 7u);
        gl_Position.y = ((phase + uv.y) / 8.0) * 2.0 - 1.0;
        // A fullscreen triangle extends to UV=2. Clip at UV.y=1 using the
        // far clip plane, so it covers exactly one rectangular phase strip.
        // This works with both GL and Vulkan clip depth; W remains 1.
        gl_Position.z = uv.y;
    }
#endif
}
