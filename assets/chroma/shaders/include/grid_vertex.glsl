#include <chroma:lighting.glsl>

uniform sampler2D MatDecSampler;
layout(location = 0) out vec2 texCoord;
layout(location = 1) flat out int cameraValid;
layout(location = 2) flat out mat4 cameraInvProj;
layout(location = 6) flat out mat4 cameraProj;
layout(location = 10) flat out vec3 cameraDown;
layout(location = 11) flat out int autoLastAddress;
layout(location = 12) flat out mat3 cameraInvRot;
layout(location = 15) flat out vec3 cameraRayOrigin;

uniform sampler2D InDepthSampler;
#include <chroma:light_grid.glsl>

void main() {
    uint count = chromaMdBits(MatDecSampler,42);
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    if (count == 0u || !chromaMdValid(MatDecSampler,0)) return;
#ifdef CHROMA_SOFT_GRID
    if (count >= uint(CHROMA_LITE_LIMIT)) return;
#else
    if (count < uint(CHROMA_LITE_LIMIT)) return;
#endif
    autoLastAddress = int(chromaMdBits(MatDecSampler, 43));
    vec2 uv = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    texCoord = uv;
    ivec2 scale=chromaScale();

    ivec2 size=textureSize(InDepthSampler,0);
    ivec2 smallSize=(size+scale-1)/scale;
    vec2 screen=(vec2(size-smallSize)+uv*vec2(smallSize))/vec2(size);
    gl_Position=vec4(screen*2.0-1.0,0.0,1.0);
    cameraValid = 1;
    cameraInvProj = chromaMdInvProj(MatDecSampler, 0);
    // View bobbing/hurt transforms include translation inside ProjMat.
    // Recover the optical centre in the same eye frame as the lamp records.
    vec4 originH = cameraInvProj * vec4(0.0, 0.0, 1.0, 0.0);
    cameraRayOrigin = originH.xyz / originH.w;
    for (int i = 0; i < 16; i++)
        cameraProj[i / 4][i % 4] = chromaMdFloat(MatDecSampler, 1 + i);
    cameraDown = normalize(chromaMdRot(MatDecSampler, 0) * vec3(0.0, -1.0, 0.0));
    cameraInvRot = transpose(chromaMdRot(MatDecSampler, 0));
}
