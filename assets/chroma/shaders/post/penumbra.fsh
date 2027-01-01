#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D ShadowSampler;
uniform sampler2D WorldSampler;
layout(location=0) out vec4 fragColor;

// Store the three distances from the lamp to a hit projected on the world
// axes. A cardinal receiver needs only one gather per disk sample. The
// central tests and the search still use the original 16-bit hit depth.
void main() {
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    int count=int(chromaMdBits(MatDecSampler,42));
    int n=chromaMapCapacity(count);
    int columns=count<=CHROMA_HIGH_UP_TO ? 8 : 16;
    ivec2 slot=pixel/(n+2);
    int lamp=slot.x+slot.y*columns;
    if(slot.x>=columns||lamp>=count)discard;
    float radius=max(chromaMdLampRadiusOf(MatDecSampler,lamp)*CHROMA_RADIUS_GAIN,0.001);
    n=chromaRadialTile(count,radius,n);
    vec4 raw=texelFetch(ShadowSampler,pixel,0);
    float l1=dot(raw.rg,vec2(256.,1.))*(1.75/257.0);
    float x=(raw.b*510.0+1.0)/float(n)-1.;
    float y=(raw.a*510.0+1.0-256.0*step(0.5,raw.a))/float(n)-1.;
    float z=1.0-abs(x)-abs(y);
    // Reserve 255 for a ray that did not hit anything within the light.
    if(l1>=1.74998) {
        fragColor=vec4(1.0);
        return;
    }
    vec3 ray=vec3(x,y,z);
    // Alpha stores a radial blocker for arbitrary model orientations.
    // The high bit separates a moving surface from a static wall. The
    // former needs a continuous near-field falloff to avoid self-shadow
    // bands. Preserve the actual distance for the penumbra search.
    vec2 wall=texelFetch(WorldSampler,pixel,0).rg;
    float radial=round(min(l1*length(ray),1.)*127.);
    bool live=any(notEqual(wall,raw.rg));
    fragColor=vec4(abs(ray)*(l1*(254.0/255.0)),(radial+(live ? 128. : 0.))/255.);
}
