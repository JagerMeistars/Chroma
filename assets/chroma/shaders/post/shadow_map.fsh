#version 450
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>
#include <chroma:lighting.glsl>
#include <chroma:shadows.glsl>

uniform sampler2D MatDecSampler;
uniform sampler2D JobsSampler;
uniform sampler2D ConeSampler;
bool outsideCone(vec3 dir,int index) {
    vec4 cone=texelFetch(ConeSampler,ivec2(index,2),0);
    return cone.a>0.0 && dot(cone.xyz*2.0-1.0,dir)<cone.a*2.0-1.0;
}
uniform sampler2D CurrentShadowMetaSampler;
layout(location = 0) out vec4 fragColor;

// Per-source directional depths. The atlas stores 8 or 16 columns.
// texelFetch consumers must fold octahedral seams before addressing a neighbour.
ivec2 chromaShadowSeam(ivec2 p, int n) {
    if (p.x < 0) { p.x = -p.x - 1; p.y = n - 1 - p.y; }
    if (p.x >= n) { p.x = 2*n - 1 - p.x; p.y = n - 1 - p.y; }
    if (p.y < 0) { p.y = -p.y - 1; p.x = n - 1 - p.x; }
    if (p.y >= n) { p.y = 2*n - 1 - p.y; p.x = n - 1 - p.x; }
    return p;
}
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    int count=int(chromaMdBits(MatDecSampler,42));
    int n=chromaMapCapacity(count);
    int columns=count<=CHROMA_HIGH_UP_TO ? 8 : 16;
    ivec2 at=pixel/(n+2);
    if(at.x>=columns) { fragColor=vec4(0.0); return; }
    int lamp=at.x+columns*at.y;
    if(lamp>=count) discard;
    // Every active tile is live. A tracked tile can only be reused after the
    // geometry, window, quantized origin and radius have all been checked.
    if (count>=CHROMA_TRACK_FROM && texelFetch(JobsSampler,ivec2(lamp,0),0).r<0.5) discard;
    int base = lamp * 8;
    if (lamp >= CHROMA_LAMPS
            || chromaVoxDecode(texelFetch(CurrentShadowMetaSampler, ivec2(base + 7, 0), 0)) != 1u) {
        fragColor = chromaVoxEncode(0u);
        return;
    }
    float radius = uintBitsToFloat(chromaVoxDecode(texelFetch(CurrentShadowMetaSampler, ivec2(base + 6, 0), 0)));
    // Shrink work, never the slot pitch. Keep the folded one-texel border.
    ivec2 local=pixel-at*(n+2);
    n=chromaRadialTile(count,radius,n);
    if(any(greaterThanEqual(local,ivec2(n+2))))discard;
    ivec2 face=chromaShadowSeam(local-1,n);
    // Both folded coordinates are odd multiples of 1/n. Unfold in integers
    // so that every equatorial ray stays exactly on its coordinate plane.
    ivec2 ab=2*face+1-n;
    int c=n-abs(ab.x)-abs(ab.y);
    if(c<0)ab=sign(ab)*(n-abs(ab.yx));
    vec3 direction=normalize(vec3(ab,c));
    if(count<CHROMA_TRACK_FROM && outsideCone(direction,lamp)) {
        fragColor=vec4(1.0,1.0,0.0,0.0);
        return;
    }
    vec3 light=chromaMapPosition(MatDecSampler,lamp);
    float distanceToBlocker = chromaTraceDistance(light, light + direction * radius);
    // R and G hold UNORM16 depth relative to radius. 65535 denotes no hit.
    // Octahedral x/y on even N tiles are odd multiples of 1/N. They fit in
    // seven bits per axis, so B and A store exact direction and hemisphere.
    float l1=dot(abs(direction),vec3(1.0));
    int q=distanceToBlocker>=radius-0.001 ? 65535 :
          int(round(clamp(distanceToBlocker*l1/max(radius*1.75,0.000001),0.0,1.0)*65535.0));
    ivec2 xy=(ab+n)>>1;
    fragColor=vec4(q>>8,q&255,xy.x,xy.y+(direction.z<0.0 ? 128:0))/255.0;
}
