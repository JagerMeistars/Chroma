#ifndef CHROMA_CLEAR_DEPTH
#define CHROMA_CLEAR_DEPTH
// Keep this side length in sync with targets.clear_depth in end_of_frame.json.
// Each texel represents an even square of native pixels, current frame only.
const int CHROMA_CLEAR_SIDE = 512;
const int CHROMA_CLEAR_TILE = 8;
#endif
