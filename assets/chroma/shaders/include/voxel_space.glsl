#ifndef CHROMA_VOXEL_SPACE
#define CHROMA_VOXEL_SPACE
// The caller includes minecraft:globals.glsl before this file.
#include <chroma:shadow_config.glsl>
#define CHROMA_VOX_CELLS 2
#define CHROMA_VOX_N 128
#define CHROMA_VOX_CELL 0.5
#define CHROMA_VOX_PUSH (CHROMA_VOX_CELL * 0.08)
#define CHROMA_VOX_SURFACES 3
#define CHROMA_VOX_META_MAGIC 0xC7313391u
#ifndef CHROMA_VOX_UPDATE_PHASES
#define CHROMA_VOX_UPDATE_PHASES 8
#endif

#if CHROMA_VOX_UPDATE_PHASES != 8
#error The atlas and the per-frame comparison require eight contiguous strips
#endif
bool chromaVoxUpdateSlice(ivec3 voxel, uint frame) {
    // Update both Y children of an occupancy cell together. This keeps
    // adjacent XZ quads and their packed coarse bit in the same phase.
    // Mask before shifting so negative world coordinates wrap identically.
    int phase = ((voxel.y & 127) >> 1) ^ ((voxel.z & 127) >> 3);
    return (phase % CHROMA_VOX_UPDATE_PHASES + CHROMA_VOX_UPDATE_PHASES)
        % CHROMA_VOX_UPDATE_PHASES == int(frame % uint(CHROMA_VOX_UPDATE_PHASES));
}

uint chromaVoxDecode(vec4 value) {
    return packUnorm4x8(value);
}
vec4 chromaVoxEncode(uint value) {
    return unpackUnorm4x8(value);
}
// The lamp and its dynamic map share the same 1/4096-block origin.
vec3 chromaShadowMapOrigin(vec3 light) {
    vec3 relative = light - CameraOffset;
    vec3 whole = floor(relative);
    return whole + floor((relative - whole) * 4096.0 + 0.5) / 4096.0 + CameraOffset;
}
ivec3 chromaVoxDims() {
#if CHROMA_STATIC_WORLD
    return CHROMA_VOX_DIMS;
#else
    return ivec3(CHROMA_VOX_N);
#endif
}
ivec3 chromaVoxOrigin() {
#if CHROMA_STATIC_WORLD
    return CHROMA_VOX_ORIGIN;
#else
    return (CameraBlockPos + ivec3(floor(-CameraOffset))) * CHROMA_VOX_CELLS
        - ivec3(CHROMA_VOX_N / 2);
#endif
}
bool chromaVoxContains(ivec3 voxel, ivec3 origin) {
    ivec3 local = voxel - origin;
    return all(greaterThanEqual(local, ivec3(0))) && all(lessThan(local, chromaVoxDims()));
}
ivec3 chromaVoxOf(vec3 cameraRelativeWorld) {
    return CameraBlockPos * CHROMA_VOX_CELLS
        + ivec3(floor((cameraRelativeWorld - CameraOffset) * float(CHROMA_VOX_CELLS)));
}
vec3 chromaVoxCentre(ivec3 voxel) {
    return (vec3(voxel - CameraBlockPos * CHROMA_VOX_CELLS) + 0.5) * CHROMA_VOX_CELL
        + CameraOffset;
}
ivec3 chromaVoxStorage(ivec3 voxel) {
#if CHROMA_STATIC_WORLD
    return voxel - CHROMA_VOX_ORIGIN;
#else
    return voxel & (CHROMA_VOX_N - 1);
#endif
}
// Each 1024x256 phase strip holds eight groups of Y layers. X and Z
// occupy the 2x2 gathers used by voxel_lod. The next row pair carries the
// other Y child. Fourteen mask/plane bits plus coverage remain unchanged.
ivec3 chromaVoxWrappedFromTexel(ivec2 p) {
    int x=p.x&127, z=((p.y>>1)&126)|(p.y&1);
    int phase=p.y>>8;
    int groupY=phase^((z>>3)&7);
    int y=((p.x>>7)<<4)|(groupY<<1)|((p.y>>1)&1);
    return ivec3(x,y,z);
}
ivec2 chromaVoxTexel(ivec3 voxel) {
    ivec3 v=chromaVoxStorage(voxel);
    int phase=((v.y>>1)^(v.z>>3))&7;
    int x=v.x|((v.y&112)<<3);
    int y=(v.z&1)|((v.y&1)<<1)|((v.z&126)<<1)|(phase<<8);
    return ivec2(x,y);
}
uint chromaVoxShift(ivec3 voxel) {
#if CHROMA_STATIC_WORLD
    return uint((chromaVoxStorage(voxel).x & 15) * 2);
#else
    return 0u;
#endif
}
// Static files keep their original sixteen two-bit cells per RGBA texel.
// One RGBA8 texel per dynamic cell holds up to three complete axis planes.
ivec2 chromaVoxSurfaceTexel(ivec3 voxel, int slot) {
    ivec2 pixel = chromaVoxTexel(voxel);
    return pixel + ivec2(slot,0);
}
uint chromaVoxData(sampler2D volume, ivec3 voxel) {
    if (!chromaVoxContains(voxel, chromaVoxOrigin())) return 0u;
#if CHROMA_STATIC_WORLD
    return (chromaVoxDecode(texelFetch(volume, chromaVoxTexel(voxel), 0))
            >> chromaVoxShift(voxel)) & 3u;
#else
    return chromaVoxDecode(texelFetch(volume, chromaVoxTexel(voxel), 0));
#endif
}

// Common case: store the original finite patch verbatim. Two ordinary
// axis planes share a 32-bit word. A half-cell spans eight sixteenths of a
// block, so each plane's axis and intercept need only five bits.
uint chromaFaceCode(uint record) {
    uint oct=record&255u;
    uint h=(record>>8u)&63u;
    bool reverse=oct==0x70u||oct==0x07u||oct==0xeeu;
    if(reverse)h=63u-h;
    uint q=(h*8u+31u)/63u;
    if(oct==0x7eu||oct==0x70u)return q;
    if(oct==0xe7u||oct==0x07u)return 9u+q;
    if(oct==0x77u||oct==0xeeu)return 18u+q;
    return 31u;
}
uint chromaDecodeFace(uint code,uint mask) {
    uint oct=code<9u?0x7eu:(code<18u?0xe7u:0x77u);
    uint h=((code%9u)*63u+4u)/8u;
    return 0x40000000u|oct|(h<<8u)|(mask<<14u);
}
uint chromaPackPair(uvec4 records) {
    // At an opaque corner the three measured faces fit in fifteen bits.
    // Bits 31:30 = 11 are reserved for these triples. A single surface
    // or a masked pair keeps the original layout and its coverage.
    if (records.z!=0u) {
        if (records.x==0u) records.xy=records.yz;
        else if (records.y==0u) records.y=records.z;
        else if ((records.x & records.y & records.z & 0x3fffc000u)==0x3fffc000u) {
            uint f0=chromaFaceCode(records.x);
            uint f1=chromaFaceCode(records.y);
            uint f2=chromaFaceCode(records.z);
            if(max(f0,max(f1,f2))<27u)
                return 0xc0000000u | f0 | (f1<<5u) | (f2<<10u);
        }
    }
    uint a=records.x,b=records.y;
    if(a==0u)return b;
    if(b==0u)return a;
    uint pa=chromaFaceCode(a),pb=chromaFaceCode(b);
    if(pa==31u||pb==31u)return a;
    uint m=(b>>14u)&65535u;
    uint coarse=uint((m&0x0033u)!=0u) | (uint((m&0x00ccu)!=0u)<<1u)
              | (uint((m&0x3300u)!=0u)<<2u) | (uint((m&0xcc00u)!=0u)<<3u);
    return 0x80000000u|pa|(pb<<5u)|(((a>>14u)&65535u)<<10u)|(coarse<<26u);
}
uvec4 chromaUnpackPair(uint record) {
    if ((record&0x80000000u)==0u) return uvec4(record,0u,0u,0u);
    if ((record & 0x40000000u)!=0u)
        return uvec4(chromaDecodeFace(record&31u,65535u),
                     chromaDecodeFace((record>>5u)&31u,65535u),
                     chromaDecodeFace((record>>10u)&31u,65535u),0u);
    uint m=(record>>26u)&15u;
    uint mask=((m&1u)!=0u?0x0033u:0u)|((m&2u)!=0u?0x00ccu:0u)|
              ((m&4u)!=0u?0x3300u:0u)|((m&8u)!=0u?0xcc00u:0u);
    return uvec4(chromaDecodeFace(record&31u,(record>>10u)&65535u),
            chromaDecodeFace((record>>5u)&31u,mask),0u,0u);
}

uvec4 chromaVoxSurfaceData(sampler2D volume, ivec3 voxel) {
    if (!chromaVoxContains(voxel, chromaVoxOrigin())) return uvec4(0u);
#if CHROMA_STATIC_WORLD
    return uvec4(chromaVoxData(volume, voxel), 0u, 0u, 0u);
#else
    ivec2 p=chromaVoxTexel(voxel);
    return chromaUnpackPair(packUnorm4x8(texelFetch(volume,p,0)));
#endif
}
bool chromaSurfelValid(uint data) { return (data & 0x40000000u) != 0u; }
uint chromaSurfelMask(uint data) { return (data >> 14u) & 65535u; }
uint chromaVoxConfidence(sampler2D volume, ivec3 voxel) {
#if CHROMA_STATIC_WORLD
    return chromaVoxData(volume, voxel) & 3u;
#else
    uvec4 data = chromaVoxSurfaceData(volume, voxel);
    if (((data.x | data.y | data.z | data.w) & 0x80000000u) != 0u) return 3u;
    for (int slot = 0; slot < CHROMA_VOX_SURFACES; ++slot)
        if (chromaSurfelValid(data[slot]) && chromaSurfelMask(data[slot]) != 0u) return 3u;
    return 0u;
#endif
}
vec3 chromaVoxLower(ivec3 voxel) {
    // Subtract integers first: conversion of absolute world positions to float
    // would lose the sub-block bounds near the world border.
    return vec3(voxel - CameraBlockPos * CHROMA_VOX_CELLS) * CHROMA_VOX_CELL
        + CameraOffset;
}
vec3 chromaSurfelNormal(uint data) {
    // Fifteen levels include zero exactly; sixteen would tilt every axis face.
    vec2 oct = vec2(data & 15u, (data >> 4u) & 15u) / 14.0 * 2.0 - 1.0;
    vec3 normal = vec3(oct, 1.0 - abs(oct.x) - abs(oct.y));
    if (normal.z < 0.0)
        normal.xy = (1.0 - abs(normal.yx))
                  * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(normal.xy, vec2(0.0)));
    return normalize(normal);
}
int chromaSurfelAxis(vec3 normal) {
    vec3 a = abs(normal);
    return a.x >= max(a.y, a.z) ? 0 : (a.y >= a.z ? 1 : 2);
}
vec3 chromaSurfelPoint(uint data, ivec3 voxel) {
    vec3 normal = chromaSurfelNormal(data);
    float offset = (float((data >> 8u) & 63u) / 63.0 - 0.5)
                 * CHROMA_VOX_CELL * dot(abs(normal), vec3(1.0));
    return chromaVoxCentre(voxel) + normal * offset;
}
uint chromaSurfelEncode(vec3 hit, vec3 normal, ivec3 voxel, uint mask) {
    if (dot(normal, normal) < 0.5) return 0u;
    normal = normalize(normal);
    vec3 cellCenter = chromaVoxCentre(voxel);
    // Rotate the quantized plane around the same center-based anchor, rather
    // than around whichever point this camera happened to observe on it.
    vec3 anchor = cellCenter + normal * dot(normal, hit - cellCenter);
    normal /= abs(normal.x) + abs(normal.y) + abs(normal.z);
    vec2 oct = normal.xy;
    if (normal.z < 0.0)
        oct = (1.0 - abs(oct.yx))
            * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(oct, vec2(0.0)));
    uvec2 encoded = uvec2(clamp(floor((oct * 0.5 + 0.5) * 14.0 + 0.5), 0.0, 14.0));
    uint word = encoded.x | (encoded.y << 4u);
    // The four octahedron corners all decode to -Z. Collapse the aliases
    // before face compression. Otherwise tiny changes of the reconstructed
    // normal can make a cardinal pair lose its second plane.
    if (word == 0x00u || word == 0x0eu || word == 0xe0u) word = 0xeeu;
    vec3 storedNormal = chromaSurfelNormal(word);
    float level = dot(storedNormal, anchor - cellCenter)
                / (CHROMA_VOX_CELL * dot(abs(storedNormal), vec3(1.0))) + 0.5;
    uint plane = uint(clamp(floor(level * 63.0 + 0.5), 0.0, 63.0));
    return word | (plane << 8u) | ((mask & 65535u) << 14u) | 0x40000000u;
}
bool chromaSurfelCoveredAxis(uint data, ivec3 voxel, vec3 point, int axis) {
    vec3 local = (point - chromaVoxLower(voxel)) / CHROMA_VOX_CELL;
    if (any(lessThan(local, vec3(-0.00004))) || any(greaterThan(local, vec3(1.00004)))) return false;
    ivec2 patchCoord = clamp(ivec2(floor(vec2(local[(axis + 1) % 3], local[(axis + 2) % 3]) * 4.0)),
                        ivec2(0), ivec2(3));
    return ((chromaSurfelMask(data) >> uint(patchCoord.x + patchCoord.y * 4)) & 1u) != 0u;
}
bool chromaSurfelCovered(uint data, ivec3 voxel, vec3 point) {
    return chromaSurfelCoveredAxis(data, voxel, point, chromaSurfelAxis(chromaSurfelNormal(data)));
}
bool chromaVoxPointOccupied(sampler2D volume, vec3 point) {
    ivec3 voxel = chromaVoxOf(point);
    uvec4 data = chromaVoxSurfaceData(volume, voxel);
#if CHROMA_STATIC_WORLD
    return (data.x & 3u) >= 2u;
#else
    if (((data.x | data.y | data.z | data.w) & 0x80000000u) != 0u) return true;
    for (int slot = 0; slot < CHROMA_VOX_SURFACES; ++slot)
        if (chromaSurfelValid(data[slot]) && chromaSurfelCovered(data[slot], voxel, point)
            && abs(dot(chromaSurfelNormal(data[slot]), point - chromaSurfelPoint(data[slot], voxel))) < 0.00001)
            return true;
    return false;
#endif
}
// A positive-length intersection with a half-open box. Parallel rays exactly on
// its upper face do not enter the cell; tangencies must not fill alpha holes.
bool chromaVoxBoxRayHit(vec3 lower, vec3 upper, vec3 rayOrigin, vec3 direction,
                      float maxDistance, out float distance) {
    float enter = 0.0, leave = maxDistance;
    distance = maxDistance;
    if (maxDistance <= 0.0 || any(greaterThanEqual(lower, upper))) return false;
    for (int axis = 0; axis < 3; ++axis) {
        if (abs(direction[axis]) < 1e-8) {
            if (rayOrigin[axis] < lower[axis] || rayOrigin[axis] >= upper[axis]) return false;
        } else {
            float a = (lower[axis] - rayOrigin[axis]) / direction[axis];
            float b = (upper[axis] - rayOrigin[axis]) / direction[axis];
            enter = max(enter, min(a, b));
            leave = min(leave, max(a, b));
        }
    }
    if (leave <= enter) return false;
    distance = enter;
    return true;
}
bool chromaVoxDataRayHit(uvec4 data, ivec3 voxel, vec3 rayOrigin, vec3 direction,
                       float maxDistance, out float distance) {
    distance = maxDistance;
    if (maxDistance <= 0.0) return false;
#if CHROMA_STATIC_WORLD
    if ((data.x & 3u) < 2u) return false;
    vec3 lower = chromaVoxLower(voxel);
    return chromaVoxBoxRayHit(lower, lower + CHROMA_VOX_CELL, rayOrigin, direction, maxDistance, distance);
#else
    if (((data.x | data.y | data.z | data.w) & 0x80000000u) != 0u) {
        vec3 lower = chromaVoxLower(voxel);
        return chromaVoxBoxRayHit(lower, lower + CHROMA_VOX_CELL, rayOrigin, direction, maxDistance, distance);
    }
    bool found = false;
    for (int slot = 0; slot < CHROMA_VOX_SURFACES; ++slot) {
        uint surface = data[slot];
        if (surface == 0u) break; // Live records are packed contiguously.
        if (!chromaSurfelValid(surface) || chromaSurfelMask(surface) == 0u) continue;
        vec3 normal = chromaSurfelNormal(surface);
        int axis = chromaSurfelAxis(normal);
        float offset = (float((surface >> 8u) & 63u) / 63.0 - 0.5)
                     * CHROMA_VOX_CELL * dot(abs(normal), vec3(1.0));
        float height = dot(normal, chromaVoxCentre(voxel) - rayOrigin) + offset;
        float denominator = dot(normal, direction);
        if (abs(denominator) < 0.0000001) {
            if (abs(height) < 0.00001 && chromaSurfelCoveredAxis(surface, voxel, rayOrigin, axis)) {
                distance = 0.0; return true;
            }
            continue;
        }
        float hit = height / denominator;
        if (hit >= 0.0 && hit < distance
            && chromaSurfelCoveredAxis(surface, voxel, rayOrigin + direction * hit, axis)) {
            distance = hit; found = true;
        }
    }
    return found;
#endif
}
bool chromaVoxRayHit(sampler2D volume, ivec3 voxel, vec3 rayOrigin, vec3 direction,
                   float maxDistance, out float distance) {
    return chromaVoxDataRayHit(chromaVoxSurfaceData(volume, voxel), voxel,
                             rayOrigin, direction, maxDistance, distance);
}
// Visibility only needs a hit, while shadow-map construction needs the nearest
// distance. Keep its nearest-hit path above unchanged.
bool chromaVoxDataRayAny(uvec4 data, ivec3 voxel, vec3 rayOrigin, vec3 direction,
                       float maxDistance) {
    if (maxDistance <= 0.0) return false;
#if CHROMA_STATIC_WORLD
    float distance;
    return chromaVoxDataRayHit(data, voxel, rayOrigin, direction, maxDistance, distance);
#else
    if (((data.x | data.y | data.z | data.w) & 0x80000000u) != 0u) {
        vec3 lower = chromaVoxLower(voxel);
        float distance;
        return chromaVoxBoxRayHit(lower, lower + CHROMA_VOX_CELL, rayOrigin, direction, maxDistance, distance);
    }
    for (int slot = 0; slot < CHROMA_VOX_SURFACES; ++slot) {
        uint surface = data[slot];
        if (surface == 0u) break; // Live records are packed contiguously.
        if (!chromaSurfelValid(surface) || chromaSurfelMask(surface) == 0u) continue;
        vec3 normal = chromaSurfelNormal(surface);
        int axis = chromaSurfelAxis(normal);
        float offset = (float((surface >> 8u) & 63u) / 63.0 - 0.5)
                     * CHROMA_VOX_CELL * dot(abs(normal), vec3(1.0));
        float height = dot(normal, chromaVoxCentre(voxel) - rayOrigin) + offset;
        float denominator = dot(normal, direction);
        if (abs(denominator) < 0.0000001) {
            if (abs(height) < 0.00001 && chromaSurfelCoveredAxis(surface, voxel, rayOrigin, axis)) return true;
            continue;
        }
        float hit = height / denominator;
        if (hit >= 0.0 && hit < maxDistance
            && chromaSurfelCoveredAxis(surface, voxel, rayOrigin + direction * hit, axis)) return true;
    }
    return false;
#endif
}
// Conservative packed occupancy is shared by nearest map tracing and the final
// visibility filter. Callers reject cells outside the current cache window.
bool chromaOccupiedLod(sampler2D volume, ivec3 absoluteCell, int level) {
#if CHROMA_STATIC_WORLD
    ivec3 cell = (absoluteCell - CHROMA_VOX_ORIGIN) >> level;
    int columns = (chromaVoxDims().x >> level) / 16;
#else
    int n = CHROMA_VOX_N >> level;
    ivec3 cell = (absoluteCell >> level) & (n - 1);
    int columns = n / 16;
#endif
    ivec2 pixel = ivec2(cell.x / 16 + columns * cell.z, cell.y);
    vec4 packed = texelFetch(volume, pixel, 0);
    uint channel = uint(packed[(cell.x & 15) >> 2] * 255.0 + 0.5);
    return ((channel >> uint((cell.x & 3) * 2)) & 3u) >= 2u;
}
#endif
