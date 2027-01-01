#ifndef CHROMA_HEIGHT_MATERIAL
#define CHROMA_HEIGHT_MATERIAL
#include <chroma:height_atlas.glsl>
#include <chroma:normal_encoding.glsl>

float chromaHeightMaterialAlpha(sampler2D atlas, vec2 uv, vec3 eyePosition, mat3 eyeToWorld,
                                ivec4 heightRegion, ivec2 diffuseOrigin) {
#if CHROMA_NORMAL_MAPS && CHROMA_HEIGHT_ATLAS_AVAILABLE
    if (heightRegion.x < 0) return 1.0;
    vec2 diffusePixel = uv * vec2(CHROMA_HEIGHT_ATLAS_SIZE) - vec2(diffuseOrigin);
    if (any(lessThan(diffusePixel, vec2(0.0))) ||
            any(greaterThanEqual(diffusePixel, vec2(heightRegion.zw)))) return 1.0;

    // Select the same mip as the diffuse sampling and clamp gradients to this sprite.
    int mip = clamp(int(floor(textureQueryLod(atlas, uv).y + 0.5)), 0, CHROMA_HEIGHT_MIP);
    ivec2 low = heightRegion.xy >> mip;
    ivec2 high = (heightRegion.xy + heightRegion.zw - 1) >> mip;
    ivec2 pixel = (heightRegion.xy + ivec2(diffusePixel)) >> mip;
    float left = texelFetch(atlas, max(pixel - ivec2(1, 0), low), mip).r;
    float right = texelFetch(atlas, min(pixel + ivec2(1, 0), high), mip).r;
    float up = texelFetch(atlas, max(pixel - ivec2(0, 1), low), mip).r;
    float down = texelFetch(atlas, min(pixel + ivec2(0, 1), high), mip).r;
    vec2 slope = vec2(left - right, down - up);

    vec3 dpdx = dFdx(eyePosition), dpdy = dFdy(eyePosition);
    vec2 duvdx = dFdx(uv), duvdy = dFdy(uv);
    if (all(equal(slope, vec2(0.0)))) return 1.0;
    float determinant = duvdx.x * duvdy.y - duvdx.y * duvdy.x;
    vec3 crossed = cross(dpdx, dpdy);
    if (abs(determinant) > 1e-16 && dot(crossed, crossed) > 1e-20) {
        vec3 n = normalize(crossed);
        if (dot(n, eyePosition) > 0.0) n = -n;
        vec3 t = (dpdx * duvdy.y - dpdy * duvdx.y) / determinant;
        vec3 b = (dpdy * duvdx.x - dpdx * duvdy.x) / determinant;
        t = normalize(t - n * dot(t, n));
        b = normalize(b - n * dot(b, n) - t * dot(b, t));
        // Texture V points down, while tangent-space Y points up.
        vec3 detail = normalize(n + slope.x * t - slope.y * b);
        return chromaEncodeMaterialNormal(normalize(eyeToWorld * n), normalize(eyeToWorld * detail));
    }
#endif
    return 1.0;
}

float chromaHeightMaterialAlpha(sampler2D atlas, vec2 uv, vec3 eyePosition, mat3 eyeToWorld) {
    ChromaHeightRegion region = chromaHeightRegion(atlas, uv);
    return chromaHeightMaterialAlpha(atlas, uv, eyePosition, eyeToWorld, region.height, region.diffuseOrigin);
}
#endif
