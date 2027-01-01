"""Focused tests for generated grayscale height fields."""
import unittest

import numpy as np

from build_vanilla_heights import height_map


class HeightMapTest(unittest.TestCase):
    def test_uniform_empty_and_fractional_alpha_are_not_baked(self):
        pixels = np.full((4, 4, 4), 255, dtype=np.uint8)
        self.assertEqual(height_map(pixels), (None, 'uniform'))
        pixels[..., 3] = 0
        self.assertEqual(height_map(pixels), (None, 'empty'))
        pixels[0, 0, 3] = 128
        self.assertEqual(height_map(pixels), (None, 'translucent'))

    def test_cutout_preserves_mask_and_ignores_hidden_color(self):
        pixels = np.full((8, 8, 4), 255, dtype=np.uint8)
        pixels[2:6, 2:6, :3] = np.arange(16, dtype=np.uint8).reshape(4, 4, 1) * 12
        pixels[:2, :, 3] = 0
        pixels[:, :2, 3] = 0
        first, reason = height_map(pixels)
        self.assertIsNone(reason)
        self.assertEqual(first.size, (8, 8))
        self.assertEqual(first.mode, 'LA')
        np.testing.assert_array_equal(np.asarray(first)[..., 1], pixels[..., 3])
        copied = pixels.copy()
        copied[copied[..., 3] == 0, :3] = 0
        second, reason = height_map(copied)
        self.assertIsNone(reason)
        np.testing.assert_array_equal(np.asarray(first), np.asarray(second))

    def test_animation_blur_does_not_cross_rectangular_frame_edges(self):
        pixels = np.full((8, 8, 4), 255, dtype=np.uint8)
        pixels[:4, :, :3] = np.arange(8, dtype=np.uint8).reshape(1, 8, 1) * 18
        pixels[4:, :, :3] = 215
        output, reason = height_map(pixels, {'width': 8, 'height': 4, 'interpolate': True})
        self.assertIsNone(reason)
        shades = np.asarray(output)
        np.testing.assert_array_equal(shades[:4], np.repeat(shades[:1], 4, axis=0))
        np.testing.assert_array_equal(shades[4:], np.full((4, 8), shades[4, 0]))

    def test_uniform_animation_frames_do_not_count_as_spatial_detail(self):
        pixels = np.full((8, 4, 4), 255, dtype=np.uint8)
        pixels[:4, :, :3] = 24
        pixels[4:, :, :3] = 200
        self.assertEqual(height_map(pixels, {'frametime': 2}), (None, 'uniform'))


if __name__ == '__main__':
    unittest.main()
