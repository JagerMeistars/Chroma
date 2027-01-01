#version 450
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>
#include <chroma:lighting.glsl>
#include <chroma:light_bounds.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D LightBoundsSampler;
layout(location=1) flat in int cameraValid;
layout(location=6) flat in mat4 cameraProj;
layout(location=0) out vec4 fragColor;

// A 128x72 mask for shadow receivers, a second one for the visible lamp core,
// and a single row of 128 one-block depth bands. Preserve light order.
void main(){
    fragColor = vec4(0.0);
    if(cameraValid == 0) return;
    ivec2 p = ivec2(gl_FragCoord.xy);
    int bank=p.x & 3;
    int first=bank<<5;
    int end=min(first+32,min(CHROMA_LAMPS,int(chromaMdBits(MatDecSampler,42))));
    if(first>=end) return;
    int band=p.x>>2;
    // The four side-plane tests of a tile are separable. Reuse a column
    // test for all 72 rows and a row test for all 128 columns.
    bool depth=p.y==4;
    bool glow=p.y==2||p.y==3;
    if(glow && CHROMA_GLOW_ENABLED == 0) return;
    int axis=p.y&1;
    if(!depth && band>=CHROMA_TILE_DIMS[axis])return;
    float width=1.0/float(CHROMA_TILE_DIMS[axis]);
    float margin=2.0/ScreenSize[axis]+1.e-5;
    float base=float(band)*width;
    float lo=(base-margin)*2.0-1.0;
    float hi=(base+width+margin)*2.0-1.0;
    mat4 t=transpose(cameraProj);
    vec2 size=vec2(length(t[axis].xyz-lo*t[3].xyz),length(t[axis].xyz-hi*t[3].xyz));
    uint mask=0u;
    for(int k=first;k<end;++k) {
        if(!depth) {
            uint packed=chromaBoundsRead(LightBoundsSampler,k);
            ivec4 bounds=chromaBoundsRect(packed);
            if((packed&(1u<<28u))==0u||band<bounds[axis]||band>bounds[axis+2])continue;
        }
        if(glow && packUnorm4x8(texelFetch(LightBoundsSampler,ivec2(k,1),0))==0u)continue;
        vec3 centre=chromaMdLampEyeOf(MatDecSampler,k);
        float radius=max(chromaMdLampRadiusOf(MatDecSampler,k)*CHROMA_RADIUS_GAIN,0.001);
        if(glow)radius=min(max(0.0,CHROMA_GLOW_RADIUS),radius);
#if CHROMA_SHADOW_PIXELATE
        else radius+=1.28/float(max(1,CHROMA_SHADOW_PIXELS_PER_BLOCK));
#endif
        radius+=0.002;
        if(depth){
            if((band>0&&-centre.z+radius<float(band))||(band<127&&-centre.z-radius>float(band+1)))continue;
        } else {
            // Distance from the sphere to each side of the tile's perspective frustum.
            vec4 clip=cameraProj*vec4(centre,1.0);
            vec2 inside=vec2(clip[axis]-lo*clip.w,hi*clip.w-clip[axis]);
            if(any(lessThan(inside,-radius*size)))continue;
        }
        mask|=1u<<uint(k&31);
    }
    fragColor=unpackUnorm4x8(mask);
}
