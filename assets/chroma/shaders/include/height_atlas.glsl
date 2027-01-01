#ifndef CHROMA_HEIGHT_ATLAS
#define CHROMA_HEIGHT_ATLAS
#include <chroma:normal_config.glsl>
#include <chroma:height_atlas_data.glsl>

struct ChromaHeightRegion {
    ivec4 height;
    ivec2 diffuseOrigin;
};

ChromaHeightRegion chromaNoHeightRegion() {
    return ChromaHeightRegion(ivec4(-1), ivec2(0));
}

#if CHROMA_NORMAL_MAPS && CHROMA_HEIGHT_ATLAS_AVAILABLE
uvec3 chromaHeightBytes(sampler2D atlas, int index) {
    ivec2 offset = ivec2(index % CHROMA_HEIGHT_TABLE_WIDTH, index / CHROMA_HEIGHT_TABLE_WIDTH);
    return uvec3(round(255.0 * texelFetch(atlas, CHROMA_HEIGHT_TABLE_ORIGIN + offset, 0).rgb));
}

uint chromaHeightWord(sampler2D atlas, int index) {
    uvec3 bytes = chromaHeightBytes(atlas, index);
    return (bytes.r << 16) | (bytes.g << 8) | bytes.b;
}

#ifdef CHROMA_HEIGHT_DIRECT
// Vanilla and the extended block atlas can have the same dimensions.
// The final 16px probe moves with the stitcher. Unknown layouts fail flat.
bool chromaIsLayout(sampler2D atlas, ivec2 pos) {
    return all(equal(ivec3(round(texelFetch(atlas,pos,0).rgb*255.0)),ivec3(161,83,203)));
}
#else
ChromaHeightRegion chromaHeightRecord(sampler2D atlas, int record, ivec2 point) {
    if (record < 2 || record > CHROMA_HEIGHT_TABLE_LENGTH - 4)
        return chromaNoHeightRegion();
    uvec3 a = chromaHeightBytes(atlas, record);
    uvec3 b = chromaHeightBytes(atlas, record + 1);
    uvec3 c = chromaHeightBytes(atlas, record + 2);
    uvec3 d = chromaHeightBytes(atlas, record + 3);
    ivec2 origin = ivec2((a.r << 8) | a.g, (a.b << 8) | b.r);
    ivec2 size = ivec2((b.g << 8) | b.b, (c.r << 8) | c.g);
    if (any(lessThan(point, origin)) || any(greaterThanEqual(point, origin + size)))
        return chromaNoHeightRegion();
    ivec2 heightOrigin = ivec2((c.b << 8) | d.r, (d.g << 8) | d.b);
    if (any(greaterThan(heightOrigin + size, CHROMA_HEIGHT_ATLAS_SIZE)))
        return chromaNoHeightRegion();
    return ChromaHeightRegion(ivec4(heightOrigin, size), origin);
}
#endif
#endif

ChromaHeightRegion chromaHeightRegion(sampler2D atlas, vec2 uv) {
#if CHROMA_NORMAL_MAPS && CHROMA_HEIGHT_ATLAS_AVAILABLE
    if (any(notEqual(textureSize(atlas, 0), CHROMA_HEIGHT_ATLAS_SIZE)))
        return chromaNoHeightRegion();
    ivec2 point = ivec2(floor(uv * vec2(CHROMA_HEIGHT_ATLAS_SIZE)));
    if (any(lessThan(point, ivec2(0))) || any(greaterThanEqual(point, CHROMA_HEIGHT_ATLAS_SIZE)))
        return chromaNoHeightRegion();
    ivec2 tile = point / 16;
#ifdef CHROMA_HEIGHT_DIRECT
    // One 24-bit word per 16x16 tile. The two layouts share a single
    // 256x256 sprite. No dependent search or four-word record on this path.
    int offset = 0;
    if (!chromaIsLayout(atlas,CHROMA_LAYOUT_A)) {
        if (!chromaIsLayout(atlas,CHROMA_LAYOUT_B)) return chromaNoHeightRegion();
        offset = 32768;
    }
    if (chromaHeightWord(atlas,0) != 0x726accu) return chromaNoHeightRegion();
    uint word = chromaHeightWord(atlas, offset + tile.y * 256 + tile.x);
    if ((word>>21u)!=5u) return chromaNoHeightRegion();
    ivec2 target = 16*ivec2(word&255u,(word>>8u)&127u);
    ivec2 base = 16*(tile-ivec2((word>>15u)&3u,(word>>17u)&3u));
    int side = 16 << int((word>>19u)&3u);
    return ChromaHeightRegion(ivec4(target,side,side),base);
#else
    uint value = chromaHeightWord(atlas, 2 + tile.y * CHROMA_HEIGHT_COLUMNS + tile.x);
    if (value == 0u || value == 0xFFFFFFu)
        return chromaNoHeightRegion();
    if (chromaHeightWord(atlas, 0) != CHROMA_HEIGHT_SIGNATURE.x ||
            chromaHeightWord(atlas, 1) != CHROMA_HEIGHT_SIGNATURE.y)
        return chromaNoHeightRegion();
    if (value < 0x800000u)
        return chromaHeightRecord(atlas, int(value), point);
    int list = int(value ^ 0x800000u);
    // A 16x16 cell can intersect at most 256 non-overlapping sprites.
    for (int i = 0; i < 256 && list + i < CHROMA_HEIGHT_TABLE_LENGTH; ++i) {
        int record = int(chromaHeightWord(atlas, list + i));
        if (record == 0) break;
        ChromaHeightRegion region = chromaHeightRecord(atlas, record, point);
        if (region.height.x >= 0) return region;
    }
#endif
#endif
    return chromaNoHeightRegion();
}
#endif
