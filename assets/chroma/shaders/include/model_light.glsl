#ifndef CHROMA_ACTOR_FILTER
#define CHROMA_ACTOR_FILTER

// The spare alpha of the penumbra grid holds radial receiver depth. A gather
// gives four neighbouring rays, with the same seam layout as the world grid.
vec2 chromaBodyProbe(vec3 dir, ivec2 origin, int n, float reference, float unit) {
    vec2 uv = chromaShadowUV(dir)*float(n)-.5;
    vec2 at = vec2(origin+ivec2(floor(uv))+1)/vec2(textureSize(PenumbraSampler,0));
    vec4 z = textureGather(PenumbraSampler,at,3).wzxy*255.;
    vec2 f = fract(uv),g=1.-f;
    vec4 w = vec4(g.x,f.x,g.x,f.x)*vec4(g.y,g.y,f.y,f.y);
    vec4 distanceToHit=(z-step(vec4(127.5),z)*128.)*unit;
    vec4 b=chromaModelCoverage(z,vec4(reference)-distanceToHit);
    return vec2(dot(b,w),dot(b*w,distanceToHit));
}

float chromaModelShadow(int lamp, vec3 delta, float radius, int count) {
    int n=chromaMapCapacity(count);
    ivec2 grid=count<=CHROMA_HIGH_UP_TO ? ivec2(lamp&7,lamp>>3) : ivec2(lamp&15,lamp>>4);
    ivec2 origin=grid*(n+2)+1;
    n=chromaRadialTile(count,radius,n);
    float dist=max(length(delta),.0001);
    vec3 axis=delta/dist;
    float unit=radius/127.;
    float reference=dist-.012-.5*unit;
    vec2 centre=chromaBodyProbe(axis,origin,n,reference,unit);
#ifndef CHROMA_SOFT_GRID
    return 1.-centre.x;
#else
    float emitter=max(.0,CHROMA_LITE_RADIUS);
    float strength=clamp(CHROMA_LITE_SOFTNESS,0.,1.);
    if(strength==0.||emitter==0.)return 1.-centre.x;
    vec3 tangent,bitangent;
    chromaPcssBasis(axis,tangent,bitangent);
    float search=min(emitter/max(.85,dist*.54),.54);
    // Sample the four quadrants. A stride of four on the golden-angle
    // filter disk would put these probes on nearly the same line.
    vec2 probes=centre;
    for(int j=0;j<4;++j) {
        vec2 offset=(vec2(j&1,(j>>1)&1)-.5)*search;
        vec3 dir=axis+tangent*offset.x+bitangent*offset.y;
        probes+=chromaBodyProbe(dir,origin,n,reference,unit);
    }
    if(probes.x<=.0001)return 1.;
    float blocker=max(probes.y/probes.x,.002);
    float angle=max(emitter*(1./blocker-1./dist),0.);
    // Smoothly bound the apparent angle for a blocker within one
    // emitter radius. Wide disks otherwise separate into visible streaks.
    angle=angle*inversesqrt(1.+angle*angle*5.);
    float soft=smoothstep(.35,1.,angle/chromaPcssTexelSlope(axis,n));
    if(soft<.0001)return 1.-centre.x;
    float shadow=centre.x;
    for(int i=0;i<CHROMA_LITE_TAPS;++i) {
        vec2 o=CHROMA_LITE_DISK[i*16/CHROMA_LITE_TAPS]*angle;
        shadow+=chromaBodyProbe(axis+tangent*o.x+bitangent*o.y,origin,n,reference,unit).x;
    }
    return 1.-mix(centre.x,shadow/(1.+float(CHROMA_LITE_TAPS)),strength*soft);
#endif
}
#endif
