"""Exercise shared height-map lookup with tightly packed native sprite rectangles."""
from contextlib import ExitStack
import json
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from zipfile import ZipFile

from PIL import Image
from build import bundle_height_pack
from height_atlas import (build_table, height_metadata, PackStack, sprite_pairs,
                          CELL, MULTIPLE, TABLE_INCLUDE, TABLE_PNG, TABLE_SPRITE)


def lookup_table(table, point):
    x, y = point
    width, height = table['atlas']
    if not (0 <= x < width and 0 <= y < height):
        return None
    words = table['words']
    index = words[2 + y // CELL * table['columns'] + x // CELL]
    records = [index] if index < MULTIPLE else words[index ^ MULTIPLE:]
    for record in records:
        if not record:
            return None
        raw = b''.join(word.to_bytes(3, 'big') for word in words[record:record + 4])
        bx, by, bw, bh, hx, hy = struct.unpack('>6H', raw)
        if bx <= x < bx + bw and by <= y < by + bh:
            return ((bx, by, bw, bh), (hx, hy))
    return None


def sprite(x, y, width=16, height=16):
    return dict(x=x, y=y, width=width, height=height)


class HeightAtlasTest(unittest.TestCase):
    def test_shared_cell_picks_the_exact_rectangle(self):
        sprites = {
            'minecraft:block/a': sprite(24, 8, 8, 8),
            'minecraft:block/a_h': sprite(0, 32, 8, 8),
            'minecraft:block/b': sprite(16, 0, 8, 16),
            'minecraft:block/b_h': sprite(8, 32, 8, 16),
            'minecraft:block/c': sprite(32, 0),
            'minecraft:block/c_h': sprite(16, 32),
            TABLE_SPRITE: sprite(0, 64, 32, 32),
        }
        layout = {'width': 64, 'height': 128, 'effective_mip': 0, 'sprites': sprites}
        sidecars = [name for name in sprites if name.endswith('_h')]
        pairs = sprite_pairs(layout, sidecars)
        table = build_table(layout, pairs, b'test atlas')
        self.assertEqual(lookup_table(table, (24, 8)), ((24, 8, 8, 8), (0, 32)))
        self.assertEqual(lookup_table(table, (23, 15)), ((16, 0, 8, 16), (8, 32)))
        self.assertEqual(lookup_table(table, (47, 15)), ((32, 0, 16, 16), (16, 32)))
        for position in ((24, 7), (32, 16), (48, 15), (-1, 0), (64, 0), (32, 128)):
            self.assertIsNone(lookup_table(table, position))

    def test_only_native_pairs_with_matching_frame_size(self):
        layout = {'sprites': {
            'minecraft:block/a': sprite(16, 16),
            'minecraft:block/a_n': sprite(32, 32),
            'minecraft:block/a_h': sprite(48, 48, 32),
        }}
        self.assertEqual(sprite_pairs(layout, ['minecraft:block/a_n']), [])
        with self.assertRaisesRegex(ValueError, 'dimensions'):
            sprite_pairs(layout, ['minecraft:block/a_h'])
        with self.assertRaisesRegex(ValueError, 'diffuse'):
            sprite_pairs(layout, ['minecraft:block/unpaired_h'])

    def test_only_height_metadata_follows_diffuse_animation(self):
        with TemporaryDirectory() as temp, ExitStack() as resources:
            original, author = Path(temp) / 'vanilla', Path(temp) / 'author'
            name = 'assets/minecraft/textures/block/test'
            diffuse, sidecar = original / (name + '.png'), author / (name + '_h.png')
            for path in (diffuse, sidecar):
                path.parent.mkdir(parents=True)
            Image.new('RGB', (16, 32), 'orange').save(diffuse)
            Image.new('L', (16, 32)).save(sidecar)
            Image.new('RGB', (16, 32)).save(author / (name + '_n.png'))
            animation = {'frames': [0, 1, 0], 'frametime': 3}
            (original / (name + '.png.mcmeta')).write_text(json.dumps({'animation': animation}))
            source = PackStack([original, author], resources)
            self.assertEqual(source.height_inputs(), [name + '_h.png'])
            metadata = height_metadata(source, source.height_inputs())
            self.assertEqual(set(metadata), {name + '_h.png.mcmeta'})
            self.assertEqual(json.loads(metadata[name + '_h.png.mcmeta']), {'animation': animation})
            Image.new('RGB', (16, 32), 'red').save(sidecar)
            with self.assertRaisesRegex(ValueError, 'grayscale'):
                height_metadata(source, source.height_inputs())

    def test_bundle_preserves_source_pngs_without_overriding_diffuse(self):
        with TemporaryDirectory() as temp:
            base, heights, lookup, output = (Path(temp) / (name + '.zip')
                                              for name in ('base', 'heights', 'lookup', 'full'))
            with ZipFile(base, 'w') as archive:
                archive.writestr('pack.mcmeta', '{"pack":{"description":"Base","pack_format":104}}')
                archive.writestr(TABLE_INCLUDE, '#define CHROMA_HEIGHT_ATLAS_AVAILABLE 0')
                archive.writestr('README.md', '[Guide](docs/README.en.md)\n')
                archive.writestr('docs/README.en.md', 'source guide')
                archive.writestr('LICENSE', 'Chroma copyright and permission')
                archive.writestr('sodium-adapter-licenses/LICENSE.md', 'Sodium notices')
            height_name = 'assets/minecraft/textures/block/stone_h.png'
            with ZipFile(heights, 'w') as archive:
                archive.writestr(height_name, b'raw height')
            data = b'#define CHROMA_HEIGHT_ATLAS_AVAILABLE 1'
            with ZipFile(lookup, 'w') as archive:
                archive.writestr(TABLE_INCLUDE, data)
                archive.writestr(TABLE_PNG, b'lookup')
            bundle_height_pack(base, heights, lookup, output)
            with ZipFile(output) as archive:
                self.assertEqual(archive.read(TABLE_INCLUDE), data)
                self.assertEqual(archive.read(height_name), b'raw height')
                self.assertEqual(json.loads(archive.read('pack.mcmeta'))['pack'], {
                    'description': 'Chroma 26.4',
                    'pack_format': 104,
                })
                self.assertFalse(any(name.split('/')[0] in {'docs', 'sodium-adapter-licenses', 'LICENSE'}
                                     for name in archive.namelist()))
                readme = archive.read('README.md').decode()
                self.assertIn('https://github.com/JagerMeistars/Chroma/blob/26.4/docs/README.en.md', readme)
                self.assertIn('Chroma copyright and permission', readme)
                self.assertIn('Sodium notices', readme)
            good = output.read_bytes()
            with ZipFile(heights, 'a') as archive:
                archive.writestr(height_name.replace('_h.png', '.png'), b'diffuse')
            with self.assertRaisesRegex(ValueError, 'diffuse'):
                bundle_height_pack(base, heights, lookup, output)
            self.assertEqual(output.read_bytes(), good)


if __name__ == '__main__':
    unittest.main()
