"""Rebuild both mip-4 block lookup tables with the game's actual stitcher."""
import argparse
from collections import Counter
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image
from check_native import PRISM, VERSION
from height_atlas import TABLE_INCLUDE, TABLE_PNG, TABLE_SPRITE, sprite_pairs, sprite_rect, write_png
from height_atlas_layout import extract


def layouts(client, metadata, prism, pack, axiom, output):
    with TemporaryDirectory(prefix='chroma-atlas-') as tmp:
        additions = Path(tmp) / 'extra-sprites.zip'
        # Mod jars do not have to expose native pack.mcmeta. Only these
        # sprites participate in the block atlas for the tested Axiom jar.
        with ZipFile(axiom) as mod, ZipFile(pack) as kit, ZipFile(additions, 'x') as z:
            z.writestr('pack.mcmeta', kit.read('pack.mcmeta'))
            for key in mod.namelist():
                if key.startswith('assets/') and '/textures/block/' in key and key.endswith(('.png', '.png.mcmeta')):
                    z.writestr(key, mod.read(key))
        for slug, stack in [('vanilla', [pack]), ('axiom', [additions, pack])]:
            dest = output / (slug + '.json')
            extract(client, stack, 4, 32768, dest, metadata_path=metadata, prism=prism)
            yield slug, json.loads(dest.read_bytes())


def table(layout, keys):
    if (layout['width'], layout['height']) != (4096, 2048):
        raise ValueError('Expected a 4096x2048 atlas')
    sprites = layout['sprites']
    if sprite_rect(sprites[TABLE_SPRITE]) != (16, 16, 256, 256):
        raise ValueError('Block lookup moved')
    x, y, w, h = sprite_rect(sprites['chroma:block/zz_chroma_layout'])
    if (w, h) != (16, 16):
        raise ValueError('Layout marker must be 16x16')
    cells = [0] * 32768
    cells[0] = 0x726ACC
    pairs = sprite_pairs(layout, keys)
    sizes = Counter()
    for (u, v, side, height), (a, b, width, length) in pairs:
        if side not in (16, 32, 64) or side != height or (u | v | a | b) & 15:
            raise ValueError('Expected square, aligned diffuse and height sprites')
        sizes[side] += 1
        for j in range(side // 16):
            for i in range(side // 16):
                k = (v // 16 + j) * 256 + u // 16 + i
                if cells[k]:
                    raise ValueError('Duplicate or reserved block atlas tile')
                value = (0xA00000 | (a >> 4) | ((b >> 4) << 8) | (i << 15) |
                         (j << 17) | ({16: 0, 32: 1, 64: 2}[side] << 19))
                cells[k] = value
                decoded = (16 * (k % 256 - ((value >> 15) & 3)), 16 * (k // 256 - ((value >> 17) & 3)),
                           16 << ((value >> 19) & 3), 16 * (value & 255), 16 * ((value >> 8) & 127))
                if decoded != (u, v, side, a, b) or value >> 21 != 5:
                    raise ValueError('GPU decode does not recover the sprite coordinates')
    info = dict(sprites=len(sprites), pairs=len(pairs), tiles=sum(v != 0 for v in cells)-1,
                sizes=dict(sorted(sizes.items())), marker=[x+8, y+8])
    return b''.join(v.to_bytes(3, 'big') for v in cells), info


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pack', type=Path, required=True)
    parser.add_argument('--axiom', type=Path, required=True, help='Local Axiom 6.2.1 jar for MC 26.4')
    parser.add_argument('--prism', type=Path, default=PRISM)
    parser.add_argument('--client-jar', type=Path)
    parser.add_argument('--client-metadata', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True, help='New directory for layout JSON and both lookup files')
    args = parser.parse_args()
    client = args.client_jar or args.prism / f'libraries/com/mojang/minecraft/{VERSION}/minecraft-{VERSION}-client.jar'
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    with ZipFile(args.pack) as z:
        keys = ['minecraft:block/' + k.rsplit('/', 1)[1][:-4] for k in z.namelist()
                if k.startswith('assets/minecraft/textures/block/') and k.endswith('_h.png')]
        pack_table = Image.open(BytesIO(z.read(TABLE_PNG))).convert('RGB').tobytes()
        constants = z.read(TABLE_INCLUDE).decode('utf-8').replace('\r\n', '\n')
    data = bytearray()
    proof = {}
    for name, layout in layouts(client, args.client_metadata, args.prism, args.pack, args.axiom, root):
        raw, proof[name] = table(layout, keys)
        data.extend(raw)
    a, b = proof['vanilla']['marker'], proof['axiom']['marker']
    if a == b:
        raise ValueError('Marker does not distinguish the layouts')
    defs = f"""#define CHROMA_HEIGHT_ATLAS_AVAILABLE 1
#define CHROMA_HEIGHT_DIRECT 1
const ivec2 CHROMA_HEIGHT_ATLAS_SIZE = ivec2(4096, 2048);
const ivec2 CHROMA_HEIGHT_TABLE_ORIGIN = ivec2(16, 16);
const int CHROMA_HEIGHT_TABLE_WIDTH = 256;
const int CHROMA_HEIGHT_MIP = 4;
const ivec2 CHROMA_LAYOUT_A = ivec2({a[0]}, {a[1]});
const ivec2 CHROMA_LAYOUT_B = ivec2({b[0]}, {b[1]});
"""
    (root / Path(TABLE_PNG).name).write_bytes(write_png(Image.frombytes('RGB', (256, 256), bytes(data))))
    (root / Path(TABLE_INCLUDE).name).write_text(defs, encoding='utf-8', newline='\n')
    proof.update(match=bytes(data)==pack_table and defs==constants, pack=sha256(args.pack.read_bytes()).hexdigest())
    (root / 'result.json').write_text(json.dumps(proof, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(proof))
    if not proof['match']:
        raise SystemExit('The two generated files differ from the pack. Inspect the new layout before replacing them.')


if __name__ == '__main__':
    main()
