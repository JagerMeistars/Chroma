#include <chroma:evaluate.glsl>

void main() {
    ivec2 size=textureSize(InDepthSampler,0);
    ivec2 scale=chromaScale();
    ivec2 smallSize=(size+scale-1)/scale;
    ivec2 index=ivec2(gl_FragCoord.xy)-(size-smallSize);
    ivec2 p=min(index*scale+chromaGridOffset(scale),size-1);
    fragColor=vec4(1.0,1.0,1.0,0.0);
    if(cameraValid==0||chromaSceneCleanY(p,size)>=0) return;
    float d=texelFetch(InDepthSampler,p,0).r;
    if (!(d>0.000001&&d<0.999999)) return;
#if CHROMA_PARTICLE_DEPTH_MASK
    if(texelFetch(InSampler,p,0).a<0.5/255.0) return;
#endif
    fragColor=chromaEvaluate((vec2(p)+0.5)/vec2(size),d,size);
}
