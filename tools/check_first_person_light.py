"""Validate the depth tags that identify lit first-person fragments."""
from pathlib import Path
import struct
import unittest

ROOT = Path(__file__).resolve().parents[1]
ONE = 0x3F800000
LEVELS = 16


def to_float(bits):
    return struct.unpack('<f', struct.pack('<I', bits))[0]


def to_bits(value):
    return struct.unpack('<I', struct.pack('<f', value))[0]


def integrate(depth):
    if not .025 <= depth < .999999:
        return ONE
    index = min(LEVELS - 1, int(max(0, (.05 / depth - .05) * 8) + .5))
    return ONE - 1 - index


class FirstPersonTest(unittest.TestCase):
    def test_tags_separate_close_overlay_from_unlit_overlay_and_world(self):
        checked = set()
        for index in range(1, 2001):
            native_depth = .025 + (.99999 - .025) * index / 2000
            tag = integrate(native_depth)
            checked.add(tag)
            self.assertGreaterEqual(to_float(tag), to_float(to_bits(.999999)))
            camera_depth = .05 + (ONE - 1 - tag) * .125
            self.assertLessEqual(abs(camera_depth - .05 / native_depth), .076)
        self.assertEqual(checked, set(range(ONE - LEVELS, ONE)))
        self.assertEqual(integrate(1.0), ONE)
        self.assertEqual(integrate(.007), ONE)

    def test_shader_routes_only_tagged_overlay_to_first_person_light(self):
        include = (ROOT / 'assets/chroma/shaders/include/first_person_depth.glsl').read_text()
        integration = (ROOT / 'assets/minecraft/shaders/core/integrate_depth.fsh').read_text()
        shade = (ROOT / 'assets/chroma/shaders/post/shade.fsh').read_text()
        self.assertIn('0x3f800000u', include)
        self.assertIn('16u', include)
        self.assertIn('chromaIntegrateFirstPersonDepth(depth)', integration)
        self.assertIn('if (depth == 0.0)', integration)
        self.assertIn('chromaFirstPersonDepth(d)', shade)
        self.assertIn('if (d >= 0.999999)', shade)
        self.assertLess(shade.index('chromaFirstPersonDepth(d)'), shade.index('bool isSky'))


if __name__ == '__main__':
    unittest.main()
