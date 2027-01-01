#ifndef CHROMA_SHADOW_FILTER
#define CHROMA_SHADOW_FILTER
#include <chroma:voxel_space.glsl>
#ifdef CHROMA_SOFT_GRID
#include <chroma:shadows.glsl>
#endif
uniform sampler2D ShadowSampler;
#ifdef CHROMA_SOFT_GRID
uniform sampler2D WorldSampler;
#endif
uniform sampler2D PenumbraSampler;
vec3 chromaShadowReceiver(vec3 receiver, vec3 normal) {
#if CHROMA_SHADOW_PIXELATE
    float subdivisions = float(max(CHROMA_SHADOW_PIXELS_PER_BLOCK, 1));
    // CameraBlockPos is integral, so this small local coordinate has exactly
    // the world grid's phase, including negative and very large world positions.
    vec3 snapped = (floor((receiver - CameraOffset) * subdivisions) + 0.5)
                 / subdivisions + CameraOffset;
    vec3 a = abs(normal);
    // Reconstructed normals carry float noise: give near-ties a stable priority.
    int axis = a.x >= max(a.y, a.z) - 0.001 ? 0 : (a.y >= a.z - 0.001 ? 1 : 2);
    if (a[axis] < 0.0001) return receiver;
    vec3 delta = snapped - receiver;
    delta[axis] = 0.0;
    // Snap the two surface axes, then solve the third on the receiver plane.
    // Slabs and sloped entity faces must not be pushed inside their own voxels.
    delta[axis] = -dot(delta, normal) / normal[axis];
    return receiver + delta;
#else
    return receiver;
#endif
}

// Seven distance bits, one moving-layer bit. Keep the wall test exact
// at this precision. Ease in nearby live blockers using world units.
vec4 chromaModelCoverage(vec4 z,vec4 gap) {
    vec4 coverage=smoothstep(vec4(.32),vec4(1.40),gap);
    return mix(smoothstep(vec4(-.015),vec4(.065),gap),coverage,step(vec4(127.5),z));
}

vec2 chromaShadowUV(vec3 direction) {
    direction /= abs(direction.x) + abs(direction.y) + abs(direction.z);
    vec2 uv = direction.xy;
    if (direction.z < 0.0)
        uv = (1.0 - abs(uv.yx)) * mix(vec2(-1), vec2(1), greaterThanEqual(uv, vec2(0)));
    return uv * 0.5 + 0.5;
}
#ifdef CHROMA_SOFT_GRID
void chromaPcssBasis(vec3 axis, out vec3 tangent, out vec3 bitangent) {
    // Frisvad's frame is continuous away from its south-pole singularity;
    // unlike a .9 axis switch, ordinary source motion cannot rotate the disk.
    if (axis.z < -0.9999999) tangent = normalize(vec3(0.0, -axis.z, axis.y));
    else {
        float a = 1.0 / (1.0 + axis.z);
        tangent = normalize(vec3(1.0 - axis.x * axis.x * a,
                                 -axis.x * axis.y * a, -axis.x));
    }
    bitangent = cross(axis, tangent);
}
float chromaPcssTexelSlope(vec3 axis,int n) {
    // Angular Jacobian of octahedral decoding at this continuous direction.
    // A texel's angular footprint varies over the octahedron.
    float scale = abs(axis.x) + abs(axis.y) + abs(axis.z);
    vec2 signs = mix(vec2(-1.0), vec2(1.0), greaterThanEqual(axis.xy, vec2(0.0)));
    vec3 dx = vec3(1.0, 0.0, -signs.x);
    vec3 dy = vec3(0.0, 1.0, -signs.y);
    if (axis.z < 0.0) {
        dx = vec3(0.0, -signs.x * signs.y, -signs.x);
        dy = vec3(-signs.x * signs.y, 0.0, -signs.y);
    }
    return min(length(dx - axis * dot(axis, dx)),
               length(dy - axis * dot(axis, dy))) * scale * (2.0 / float(n));
}
const vec2 CHROMA_SEARCH_DISK[9] = vec2[9](
    vec2(0.0000000000, 0.0000000000),
    vec2(-0.2606992670, 0.2388218838),
    vec2(0.0437128626, -0.4980855204),
    vec2(0.3725911869, 0.4859792253),
    vec2(-0.6962975829, -0.1231652390),
    vec2(0.6670471304, -0.4243207817),
    vec2(-0.2248239243, 0.8363337869),
    vec2(-0.4311390418, -0.8301319935),
    vec2(0.9393212956, 0.3430386329));

#endif

// The search needs the direction of the actual map ray. Reusing the probe
// direction here would turn the receiver itself into a false blocker.
vec3 chromaShadowHit(vec3 vector,ivec2 tile,int size,float radius) {
    ivec2 texel=clamp(ivec2(chromaShadowUV(vector)*float(size)),ivec2(0),ivec2(size-1));
    vec4 tex=texelFetch(ShadowSampler,tile+texel,0);
    float l1=dot(tex.xy,vec2(256.,1.))*(radius*(1.75/257.0));
    float u=(tex.z*510.0+1.0)/float(size)-1.;
    float v=(tex.w*510.0+1.0-256.0*step(0.5,tex.w))/float(size)-1.;
    float w=(1.-abs(u)-abs(v))*(1.-2.*step(0.5,tex.w));
    return l1>=radius*1.74998 ? (1.0+2.0*radius)*vector : vec3(u,v,w)*l1;
}
#ifdef CHROMA_SOFT_GRID
const vec2 CHROMA_LITE_DISK[16] = vec2[16](
    vec2(0.1767766953, 0.0000000000),
    vec2(-0.2257721880, 0.2068258183),
    vec2(0.0345580522, -0.3937711785),
    vec2(0.2845712195, 0.3711727644),
    vec2(-0.5222231871, -0.0923739293),
    vec2(0.4946953920, -0.3146847139),
    vec2(-0.1654659281, 0.6155250008),
    vec2(-0.3155614668, -0.6075944047),
    vec2(0.6846421610, 0.2500302208),
    vec2(-0.7122560869, 0.2940089567),
    vec2(0.3433545007, -0.7337286193),
    vec2(0.2537302385, 0.8089319910),
    vec2(-0.7647458905, -0.4431858785),
    vec2(0.8971339843, -0.1972323865),
    vec2(-0.5475069078, 0.7787722298),
    vec2(-0.1264867689, -0.9760896974));
vec2 chromaAxisProbe(vec3 dir, float height, float bias, int n, ivec2 tile, float radius, vec3 absN) {
    vec2 uv=chromaShadowUV(dir)*float(n)-.5;
    vec2 f=fract(uv);
    vec2 at=vec2(tile+ivec2(floor(uv))+1)/vec2(textureSize(PenumbraSampler,0));
    int index=absN.x>max(absN.y,absN.z)?0:(absN.y>absN.z ? 1:2);
    vec4 q;
    if(index==1)q=textureGather(PenumbraSampler,at,1);
    else if(index==0)q=textureGather(PenumbraSampler,at,0);
    else q=textureGather(PenumbraSampler,at,2);
    // Round the reference with the same scale as the stored projection.
    // Equal values are lit, including a ray ending on the receiving face.
    vec4 z=q.wzxy*255.;
    vec4 lit=step(vec4(floor((height-bias)*(254.0/radius)+0.50)-.1),z);
    vec2 g=1.0-f;
    vec4 weights=vec4(g.x,f.x,g.x,f.x)*vec4(g.y,g.y,f.y,f.y);
    return vec2(dot(weights,lit),1.);
}
#endif

// Shadow coordinates are folded octahedral directions. Each map value is the
// L1 length of the hit vector. The dot against a receiver plane now uses raw
// octahedral coordinates, without normalizing four neighbours per receiver.
float chromaShadow(int lamp, vec3 receiver, vec3 normal, vec3 light, float lightRadius, int count, bool model) {
    vec3 delta = receiver - light;
    float height = -dot(delta,normal);
    if (!(height>0.000001)) return 1.0;
    vec3 an = abs(normal);
    float bias = min(height*0.5, max(max(an.x,an.y),an.z)>0.99999 ? 0.005 : 0.035);
    int n=chromaMapCapacity(count);
    ivec2 grid=count<=CHROMA_HIGH_UP_TO ? ivec2(lamp&7,lamp>>3) : ivec2(lamp&15,lamp>>4);
    ivec2 tile=grid*(n+2)+1;
    n=chromaRadialTile(count,lightRadius,n);
#ifdef CHROMA_ISOLATED_PIXEL
    // Isolated wires and disoccluded pixels have no trustworthy neighbours.
    // Re-evaluate the actual light list with one plane test per active light.
    if (model) {
        ivec2 offset=clamp(ivec2(chromaShadowUV(delta)*float(n)),ivec2(0),ivec2(n-1));
        float z=texelFetch(PenumbraSampler,tile+offset,0).a*255.;
        float unit=lightRadius/127.;
        float gap=length(delta)-.012-(z-step(127.5,z)*128.+.5)*unit;
        return 1.-chromaModelCoverage(vec4(z),vec4(gap)).x;
    }
    vec3 hit=chromaShadowHit(delta,tile,n,lightRadius);
    float proj=-dot(hit,normal);
    float threshold=height-min(bias,0.055*height*inversesqrt(dot(delta,delta)));
    return proj<=0.0 ? 1.0 : step(threshold,proj);
#else
    vec2 uv=chromaShadowUV(delta)*float(n)-0.5;
    ivec2 p=ivec2(floor(uv));
    vec2 f=fract(uv);

    // All tiles have a one-texel reflected border. One quad can cross two
    // seams at a pole, but it can never sample an adjacent emitter.
    vec2 at=vec2(tile+p+1)/vec2(textureSize(ShadowSampler,0));
    vec4 high=textureGather(ShadowSampler,at,0).wzxy;
    vec4 low =textureGather(ShadowSampler,at,1).wzxy;
    vec4 depth=(high*(256.0/257.0)+low*(1.0/257.0))*(lightRadius*1.75);
    vec4 x=(textureGather(ShadowSampler,at,2).wzxy*510.0+1.0)/float(n)-1.0;
    vec4 code=textureGather(ShadowSampler,at,3).wzxy*255.0;
    vec4 flip=step(vec4(127.5),code);
    vec4 y=((code-128.0*flip)*2.0+1.0)/float(n)-1.0;
    vec4 z=(1.0-abs(x)-abs(y))*(1.0-2.0*flip);
    vec4 cosN=-(x*normal.x+y*normal.y+z*normal.z);
    vec4 valid=step(vec4(0.00001),cosN);
    vec4 threshold=height-min(vec4(bias),0.055*cosN*inversesqrt(x*x+y*y+z*z));
    vec4 pass=step(threshold,depth*cosN);
    pass=max(pass,step(vec4(lightRadius*1.74999),depth));
    vec2 g=1.0-f;
    vec4 weights=vec4(g.x,f.x,g.x,f.x)*vec4(g.y,g.y,f.y,f.y)*valid;
    float sum=dot(weights,vec4(1.0));
    float visibility=sum>0.000001 ? clamp(dot(pass,weights)/sum,0.0,1.0) : 1.0;

#ifndef CHROMA_SOFT_GRID
    return visibility;
#else
    // A compact PCSS search. Weight the central four rays as one probe.
    // The eight wider probes are tangent to the emitter, never to the screen.
    // The penumbra follows the viewer, independently of lamp order or yaw.
    // At high lamp counts the expensive path still shades nearby lamps.
    float crowd=smoothstep(16.0,32.0,float(count));
    float detail=1.0-crowd*smoothstep(8.0,13.0,length(light));
    if (detail<=0.0001) return visibility;
    float dist=length(delta);
    vec3 axis=delta/dist;
    vec3 tangent, bitangent;
    chromaPcssBasis(axis,tangent,bitangent);
    float emitter=max(0.0,CHROMA_LITE_RADIUS);
    float searchAngle=min(emitter/max(0.5,dist*0.2),1.0);
    vec4 axialDepth=depth*(x*axis.x+y*axis.y+z*axis.z);
    vec4 blocked=(1.0-pass)*weights*(1.0-step(vec4(dist),axialDepth));
    float blockerSum=dot(axialDepth,blocked);
    float blockerWeight=dot(blocked,vec4(1.0));
    for(int j=1;j<=8;++j) {
        vec2 offset=CHROMA_SEARCH_DISK[j]*searchAngle;
        vec3 sampleDir=axis+tangent*offset.x+bitangent*offset.y;
        vec3 hit=chromaShadowHit(sampleDir,tile,n,lightRadius);
        float axial=dot(hit,axis);
        float plane=-dot(hit,normal);
        float allowance=min(bias,0.055*plane*inversesqrt(max(dot(hit,hit),1.e-8)));
        if(plane>0.0 && plane<height-allowance && axial>0.0001 && axial<dist) {
            blockerSum+=axial;
            blockerWeight+=1.0;
        }
    }
    bool mixed=any(notEqual(pass,pass.xxxx));
    if (blockerWeight<=0.000001 && !mixed) return visibility;

    // Similar triangles give zero penumbra at contact. A mixed comparison
    // below one angular texel gets a finite-patch ray to the actual receiver.
    float blocker=blockerWeight>0.000001 ? clamp(blockerSum/blockerWeight,0.002,dist) : dist;
    float angle=clamp(emitter*(1.0/blocker-1.0/dist),0.0,1.0);
    float stride=chromaPcssTexelSlope(axis,n);
    float soft=smoothstep(0.5*stride,stride,angle);
    float traceWeight=1.0-smoothstep(16.0,24.0,float(count));
    // Never replace a live silhouette with a ray from the world-only cache.
    if (traceWeight>0.0 && soft<1.0 && mixed && dist<32.0 &&
        all(equal(textureGather(WorldSampler,at,0).wzxy,high)) &&
        all(equal(textureGather(WorldSampler,at,1).wzxy,low))) {
        vec3 target=receiver+normal*bias;
        float hit=chromaTraceDistance(light,target);
        float hard=step(length(target-light)-0.00055,hit);
        visibility=mix(visibility,hard,detail*traceWeight);
    }
    if(soft<=0.0001) return visibility;

    // Interior taps use area coverage on axis-aligned faces. Slopes still
    // need all three coordinates of a hit. Ignore the opposite hemisphere.
    vec2 filtered=vec2(0.0);
    for(int j=0;j<CHROMA_LITE_TAPS;++j) {
        int i=j*16/CHROMA_LITE_TAPS;
        vec2 tap=CHROMA_LITE_DISK[i];
        vec3 tilt=tangent*tap.x+bitangent*tap.y;
        if(height+emitter*dot(tilt,normal)<=0.0) continue;
        vec3 dir=axis+angle*tilt;
        if(max(max(an.x,an.y),an.z)>0.99999) {
            if(dot(dir,normal)<0.0)
                filtered+=chromaAxisProbe(dir,height,bias,n,tile,lightRadius,an);
        } else {
            vec3 hit=chromaShadowHit(dir,tile,n,lightRadius);
            float plane=-dot(hit,normal);
            filtered+=vec2(step(height-bias,plane),step(0.000001,plane));
        }
    }
    float value=filtered.y>0.0 ? filtered.x/filtered.y : visibility;
    return mix(visibility,value,soft*detail*clamp(CHROMA_LITE_SOFTNESS,0.0,1.0));
#endif
#endif
}
#endif
