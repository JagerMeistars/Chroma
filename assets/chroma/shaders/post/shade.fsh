#version 450
#extension GL_ARB_separate_shader_objects : require
#define CHROMA_ISOLATED_PIXEL 1
#include <chroma:evaluate.glsl>
// Irradiance is evaluated in a smaller region of a native-size scratch image.
// The scene colour is never downsampled. This pass re-reads full-resolution
// material, depth, first-person tags and local emission.
uniform sampler2D IrradianceSampler;
vec4 chromaGatherLight(ivec2 ipx, vec2 suv, float depth, ivec2 size, vec2 slope, ivec2 scale) {
    if (all(equal(scale,ivec2(1)))) {
        vec4 direct=texelFetch(IrradianceSampler,ipx,0);
        if(direct.r<=direct.a+.01) return direct;
    } else {
        ivec2 smallSize=(size+scale-1)/scale;
        ivec2 first=size-smallSize;
        ivec2 offset=chromaGridOffset(scale);
        ivec2 anchor=max(ipx-offset,ivec2(0));
        ivec2 lo=min(anchor/scale,smallSize-1);
        ivec2 hi=min(lo+1,smallSize-1);
        ivec2 p0=min(lo*scale+offset,size-1);
        ivec2 p1=min(hi*scale+offset,size-1);
        vec2 f=clamp(vec2(ipx-p0)/vec2(max(p1-p0,ivec2(1))),0.0,1.0);
        vec4 sx=vec4(p0.x,p1.x,p0.x,p1.x);
        vec4 sy=vec4(p0.y,p0.y,p1.y,p1.y);
        vec4 z=vec4(texelFetch(InDepthSampler,p0,0).r,
                    texelFetch(InDepthSampler,ivec2(p1.x,p0.y),0).r,
                    texelFetch(InDepthSampler,ivec2(p0.x,p1.y),0).r,
                    texelFetch(InDepthSampler,p1,0).r);
        // Only compare depth after removing the projected slope of the
        // native pixel. Prevent a floor sample from colouring the wall beside it.
        vec4 error=z-depth-slope.x*(sx-float(ipx.x))-slope.y*(sy-float(ipx.y));
        float tolerance=depth*(scale.x>=4 ? 0.0035 : 0.001)*float(scale.x);
        vec4 k=max(vec4(0),1.0-abs(error)/max(1.e-7,tolerance));

        // At the last row or column the second weight is zero. Keep both
        // samples inside the scratch region even for a 1x1 render target.
        ivec2 startPixel=first+lo;
        ivec2 endPixel=first+hi;
        vec4 a=texelFetch(IrradianceSampler,startPixel,0);
        vec4 b=texelFetch(IrradianceSampler,ivec2(endPixel.x,startPixel.y),0);
        vec4 c=texelFetch(IrradianceSampler,ivec2(startPixel.x,endPixel.y),0);
        vec4 d=texelFetch(IrradianceSampler,endPixel,0);
        // Tighten the interpolation only across a large lighting discontinuity.
        // In the penumbra the response remains bilinear.
        vec4 l=vec4(a.w,b.w,c.w,d.w);
        float spread=max(max(l.x,l.y),max(l.z,l.w))-min(min(l.x,l.y),min(l.z,l.w));
        vec2 bump=smoothstep(vec2(.14),vec2(.86),f);
        vec2 pick=mix(f,bump,smoothstep(.18,.55,spread));
        vec4 weights=k*k*vec4(1.-pick.x,pick.x,1.-pick.x,pick.x)*vec4(1.-pick.y,1.-pick.y,pick.y,pick.y);
        weights *= step(vec4(a.x,b.x,c.x,d.x),vec4(a.w,b.w,c.w,d.w)+0.01);
        float sum=dot(weights,vec4(1));
        vec4 light=a*weights.x+b*weights.y+c*weights.z+d*weights.w;
        // An isolated wire or the edge of an object may have no same-surface
        // neighbour. Shade it directly with the same lamps, this frame.
        float edge=max(max(weights.x,weights.y),max(weights.z,weights.w));
        // On the wider grid a single supported neighbour can be the
        // only native sample of a narrow face. Never reuse an empty tap.
        if (sum>0.42 || edge>0.12 || (scale.x>=4 && sum>0.0001)) return light/sum;
    }
    return chromaEvaluate(suv,depth,size);
}
uniform sampler2D LightBoundsSampler;
#include <chroma:source_glow.glsl>
vec3 chromaGlowAt(vec2 uv,float depth,bool sky) {
    vec3 total=vec3(0.0);
#if CHROMA_GLOW_ENABLED
    ivec2 tile=clamp(ivec2(uv*vec2(CHROMA_TILE_DIMS)),ivec2(0),CHROMA_TILE_DIMS-1);
    int count=min(128,int(chromaMdBits(MatDecSampler,42)));
    ivec2 t=ivec2(tile.x*4,tile.y+72);
    uint banks=packUnorm4x8(texelFetch(TileSampler,ivec2(tile.x,tile.y+145),0));
    if(banks==0u)return total;
    vec3 ray=normalize(reconstructEyePosAt(uv,0.5,cameraInvProj)-cameraRayOrigin);
    float range=sky ? 1.e20 : length(reconstructEyePosAt(uv,depth,cameraInvProj)-cameraRayOrigin);
    while(banks!=0u) {
        int bank=findLSB(banks);
        banks&=banks-1u;
        uint mask=packUnorm4x8(texelFetch(TileSampler,t+ivec2(bank,0),0));
        while(mask!=0u) {
            int k=bank*32+findLSB(mask);
            mask&=mask-1u;
            vec3 centre=chromaMdLampEyeOf(MatDecSampler,k);
            float radius=max(chromaMdLampRadiusOf(MatDecSampler,k)*RADIUS_GAIN,0.001);
            float strength=chromaSourceGlow(centre,radius,ray,range,k);
            if(strength>0.0) {
                float intensity=max(chromaMdRenderIntensity(MatDecSampler,k)*INTENSITY_GAIN,0.0);
                total+=texelFetch(ColorSampler,ivec2(k,0),0).rgb*(intensity*strength);
            }
        }
    }
#endif
    return total;
}
void main() {
    vec3 albedo = texture(InSampler, texCoord).rgb;
    vec2 suv = texCoord;
    ivec2 ipx = ivec2(gl_FragCoord.xy);
    ivec2 frameSize = textureSize(InSampler, 0);
    int cleanY = chromaSceneCleanY(ipx, frameSize);
    if (cleanY >= 0) {
        albedo = texelFetch(InSampler, ivec2(ipx.x, cleanY), 0).rgb;
        suv.y = (float(cleanY) + 0.5) / float(frameSize.y);
    }
    float d = chromaDepth(suv);
    // Screen-space depth is affine across each triangle, including perspective.
    // Derivatives are taken before the first non-uniform return.
    vec2 slope = vec2(dFdx(d),dFdy(d)/dFdy(gl_FragCoord.y));
    slope = mix(slope,vec2(0.0),greaterThan(abs(slope),vec2(d*0.018)));
    if (d >= 0.999999) {
        // Exactly 1.0 still covers non-world pixels that must remain unlit.
        vec3 overlayColor = cameraValid != 0 && chromaFirstPersonDepth(d)
            ? chromaFirstPersonColor(albedo, suv, frameSize, d) : albedo;
        fragColor = vec4(overlayColor, 1.0);
        return;
    }
#if !CHROMA_STATIC_WORLD && CHROMA_PARTICLE_DEPTH_MASK
    // Opaque particles keep their native colour/depth test and carry alpha=0
    // as an observed-geometry exclusion tag. OIT particles use the depth tag.
    if (d > 0.000001 && texelFetch(InSampler, ivec2(suv * vec2(frameSize)), 0).a < 0.5 / 255.0) {
        fragColor = vec4(albedo, 1.0);
        return;
    }
#endif
    bool isSky = d <= 0.000001;
    if (cameraValid == 0) {
        fragColor = vec4(albedo, 1.0);
        return;
    }

    vec3 outc=albedo;
    if (!isSky) {
        vec4 energy=chromaGatherLight(ivec2(suv*vec2(frameSize)),suv,d,frameSize,slope,chromaScale());
        outc=chromaLitColor(albedo,energy.rgb,energy.a);
    }
    vec3 glow=chromaGlowAt(suv,d,isSky);
    outc+=max(vec3(1.0)-outc,vec3(0.0))*(vec3(1.0)-exp(-glow));
    fragColor=vec4(outc,1.0);
}
