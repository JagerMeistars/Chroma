#ifndef CHROMA_LIGHT_GRID
#define CHROMA_LIGHT_GRID
// The two light passes are mutually exclusive. Both use the same grid as
// the full-size resolve. One extra horizontal sample per twelve pixels
// helps the silhouettes of pillars and thin vertical bars.
ivec2 chromaScale() {
    int count = int(chromaMdBits(MatDecSampler, 42));
    if (count <= CHROMA_NATIVE_UP_TO) return ivec2(1);
    if (count <= CHROMA_FEW_MAX) return ivec2(CHROMA_FEW_STRIDE);
    if (count <= CHROMA_DETAIL_MAX) return ivec2(CHROMA_LIGHT_SCALE, CHROMA_LIGHT_SCALE_Y);
    if (count<=16) return ivec2(3);
    return ivec2(count >= CHROMA_DENSE_FROM ? CHROMA_DENSE_SCALE : CHROMA_MID_STRIDE);
}
ivec2 chromaGridOffset(ivec2 scale) {
    return scale.x == scale.y ? (scale - 1) / 2 : scale / 2;
}
#endif
