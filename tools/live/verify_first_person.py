"""Compare two first-person HUD on/off screenshot pairs on a static, well-lit wall.

Use the same camera, empty hand, skin, GUI scale, resolution and lighting.
A pair from an unmodified client establishes the expected silhouette. F1
removes the hand and reveals the background separately for each client.
"""
from argparse import ArgumentParser
from pathlib import Path

import numpy as np
from PIL import Image


def compare(native, native_hidden, packed, packed_hidden, left=False):
    shape = native.shape
    if any(frame.shape != shape for frame in (native_hidden, packed, packed_hidden)):
        raise ValueError("All four screenshots must have identical dimensions")
    # Stay clear of the centre crosshair, hotbar and recipe notifications.
    h, w = shape[:2]
    side = slice(0, w // 3) if left else slice(2 * w // 3, w)
    region = np.s_[h // 2:, side]
    expected = native[region].astype(np.float32) - native_hidden[region]
    actual = packed[region].astype(np.float32) - packed_hidden[region]
    silhouette = np.max(np.abs(expected), axis=2) >= 16
    pixels = int(silhouette.sum())
    if pixels < 0.02 * silhouette.size:
        raise ValueError("Reference hand is absent or too close in colour to the wall")
    # A faint outline can cover the expected area while losing almost all RGB.
    a, b = expected[silhouette], actual[silhouette]
    retained = (a * b).sum(axis=1) / (a * a).sum(axis=1)
    return pixels, float(np.mean(retained >= 0.8))


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("native_hidden", type=Path)
    parser.add_argument("packed", type=Path)
    parser.add_argument("packed_hidden", type=Path)
    parser.add_argument("--left", action="store_true", help="Left main hand")
    args = parser.parse_args()
    frames = []
    for path in (args.native, args.native_hidden, args.packed, args.packed_hidden):
        with Image.open(path) as image:
            frames.append(np.asarray(image.convert("RGB")))
    pixels, fraction = compare(*frames, left=args.left)
    print(f"{pixels} reference pixels, {fraction:.2%} retain at least 80% of native contrast")
    if fraction < 0.95:
        raise SystemExit("First-person visibility regression or mismatched scenes")


if __name__ == "__main__":
    main()
