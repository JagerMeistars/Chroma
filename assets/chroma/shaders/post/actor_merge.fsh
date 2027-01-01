#version 450
#extension GL_ARB_separate_shader_objects : require
#include <chroma:lighting.glsl>
#include <chroma:shadow_config.glsl>
#include <chroma:clear_depth.glsl>
uniform sampler2D MatDecSampler;
uniform sampler2D WorldSampler;
uniform sampler2D ClearanceSampler;
uniform sampler2D InDepthSampler;
uniform sampler2D MainColorSampler;
layout(location=0) flat in mat4 clipFromWorld;
layout(location=4) flat in vec4 clipBounds;
layout(location=5) flat in vec2 viewRange;
layout(location=6) flat in vec2 depthParams;
layout(location=0) out vec4 fragColor;

// Intersect homogeneous half spaces. This also works for lamps behind the eye.
bool chromaClipActor(vec3 p, vec3 d, inout vec2 span) {
    vec3 inverseD=mix(vec3(1),vec3(-1),lessThan(d,vec3(0)))/max(abs(d),vec3(1.e-12));
    vec3 t=-p*inverseD;
    vec3 lo=mix(vec3(span.x),t,greaterThanEqual(d,vec3(0)));
    vec3 hi=mix(vec3(span.y),t,lessThan(d,vec3(0)));
    span=vec2(max(max(lo.x,lo.y),max(lo.z,span.x)),min(min(hi.x,hi.y),min(hi.z,span.y)));
    return span.x<span.y;
}

// Reverse-Z gives an affine inverse view distance in screen space. Use the
// span of the actual ray inside each pixel, including a ray normal to screen.
bool chromaCrossing(float inv0, float delta, vec2 depths, vec2 scale, vec2 margin, inout vec2 span) {
    vec2 inv=max(depths*depthParams.x+depthParams.y,vec2(1.e-7));
    // Stay in inverse view distance, including the conservative half-precision
    // error for a tile. The inner pixel test uses full precision.
    vec2 limits=inv/max(scale+inv*margin,vec2(.001));
    if(abs(delta)<1.e-8) return inv0<=limits.x && inv0>=limits.y;
    vec2 t=(limits-inv0)/delta;
    span.x=max(span.x,min(t.x,t.y));
    span.y=min(span.y,max(t.x,t.y));
    return span.x<=span.y;
}

float chromaActorDistance(vec3 light, vec3 direction, float limit) {
    vec4 a=clipFromWorld*vec4(light,1);
    vec4 b=clipFromWorld*vec4(direction,0);
    vec2 span=vec2(.002,limit);
    if(!chromaClipActor(vec3(a.xy-clipBounds.xy*a.w,a.w-viewRange.x),
                        vec3(b.xy-clipBounds.xy*b.w,b.w),span))return limit;
    if(!chromaClipActor(vec3(clipBounds.zw*a.w-a.xy,viewRange.y-a.w),
                        vec3(clipBounds.zw*b.w-b.xy,-b.w),span))return limit;
    vec4 p0=a+b*span.x,p1=a+b*span.y;
    ivec2 size=textureSize(InDepthSampler,0);
    vec2 inv=1.0/vec2(p0.w,p1.w);
    float dinv=inv.y-inv.x;
    vec2 origin=(p0.xy*inv.x*.5+.5)*vec2(size);
    vec2 finish=(p1.xy*inv.y*.5+.5)*vec2(size);
    vec2 move=finish-origin;
    vec2 startTile=origin/float(CHROMA_CLEAR_TILE);
    vec2 delta=move/float(CHROMA_CLEAR_TILE);
    ivec2 last=min(size/CHROMA_CLEAR_TILE,ivec2(CHROMA_CLEAR_SIDE))-1;
    ivec2 tile=clamp(ivec2(floor(startTile)),ivec2(0),last);
    ivec2 cellStep=ivec2(sign(delta));
    vec2 stride=1.0/max(abs(delta),vec2(1.e-9));
    vec2 edge=vec2(tile)+step(vec2(0),delta);
    vec2 next=mix(vec2(1.e9),abs(edge-startTile)*stride,greaterThan(abs(delta),vec2(1.e-9)));
    float from=0.;
    for(int j=0;j<2*CHROMA_CLEAR_SIDE;++j) {
        float to=min(1.0,min(next.x,next.y));
        uint packedTile=packUnorm4x8(texelFetch(ClearanceSampler,tile,0));
        if((packedTile&0x40000000u)!=0u) {
            vec2 depths=unpackHalf2x16(packedTile&0x3fffffffu);
            vec2 range=vec2(from,to);
            if(chromaCrossing(inv.x,dinv,depths,vec2(.9985,1.0015),vec2(-.012,.21),range)) {
                int count=clamp(int(ceil(max(abs(move.x),abs(move.y))*(range.y-range.x))),1,CHROMA_CLEAR_TILE);
                float lengthStep=(range.y-range.x)/float(count);
                for(int i=0;i<count;++i) {
                    float centre=range.x+lengthStep*(float(i)+.5);
                    ivec2 px=clamp(ivec2(origin+centre*move),ivec2(0),size-1);
                    float tag=texelFetch(MainColorSampler,px,0).a;
                    if (!chromaEntityShadowTag(tag)) continue;
                    float z=texelFetch(InDepthSampler,px,0).r;
                    if(z<.000001||z>=.999999)continue;
                    vec2 sampleSpan=centre+lengthStep*vec2(-.5,.5);
                    if(chromaCrossing(inv.x,dinv,vec2(z),vec2(1.),vec2(-.005,.18),sampleSpan)) {
                        float s=sampleSpan.x;
                        return mix(span.x*inv.x,span.y*inv.y,s)/max(1.e-7,inv.x+dinv*s);
                    }
                }
            }
        }
        if(to>=1.)break;
        from=to;
        bool useX=next.x<=next.y;
        if(useX){next.x+=stride.x;tile.x+=cellStep.x;}
        else{next.y+=stride.y;tile.y+=cellStep.y;}
        if(any(lessThan(tile,ivec2(0)))||any(greaterThan(tile,last)))break;
    }
    return limit;
}

void main() {
    ivec2 pixel=ivec2(gl_FragCoord.xy);
    vec4 world=texelFetch(WorldSampler,pixel,0);
    fragColor=world;
    if(viewRange.y<=0.0)return;
    int count=int(chromaMdBits(MatDecSampler,42));
    int n=chromaMapCapacity(count);
    int columns=count<=CHROMA_HIGH_UP_TO ? 8 : 16;
    ivec2 slot=pixel/(n+2);
    int lamp=slot.x+slot.y*columns;
    if(slot.x>=columns||lamp>=count)return;
    float radius=max(.001,chromaMdLampRadiusOf(MatDecSampler,lamp)*CHROMA_RADIUS_GAIN);
    ivec2 local=pixel-slot*(n+2);
    n=chromaRadialTile(count,radius,n);
    if(any(greaterThanEqual(local,ivec2(n+2))))return;
    // Reuse the exact folded ray from the world atlas, including its seam.
    ivec2 code=ivec2(round(world.ba*255.0));
    if(all(equal(code,ivec2(0)))&&world.r==1.0&&world.g==1.0)return;
    ivec2 ab=2*ivec2(code.x,code.y&127)+1-n;
    int c=(n-abs(ab.x)-abs(ab.y))*(code.y>=128 ? -1:1);
    vec3 ray=vec3(ab,c)/float(n);
    float lengthRay=length(ray);
    float maxDistance=min(radius,dot(world.rg,vec2(256,1))*(1.75/257.0)*radius*lengthRay);
    float hit=chromaActorDistance(chromaMapPosition(MatDecSampler,lamp),ray/lengthRay,maxDistance);
    if(hit>=maxDistance-.0001)return;
    int q=int(round(clamp(hit/(lengthRay*radius*1.75),0.,1.)*65535.));
    fragColor.rg=vec2(q>>8,q&255)/255.;
}
