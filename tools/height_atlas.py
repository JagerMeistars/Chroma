"""Calibrate an atlas lookup overlay for height sidecars in the selected resource packs."""
import argparse
from collections import defaultdict
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZIP_DEFLATED

from PIL import Image, ImageChops
from height_atlas_layout import extract
from check_native import AUDIT, PRISM, VERSION

TABLE_SPRITE = 'chroma:block/height_lookup'
TABLE_PNG = 'assets/chroma/textures/block/height_lookup.png'
TABLE_INCLUDE = 'assets/chroma/shaders/include/height_atlas_data.glsl'
CELL = 16
MULTIPLE = 1 << 23


def sprite_rect(region):
    return tuple(region[key] for key in ('x', 'y', 'width', 'height'))


def sprite_pairs(layout, sidecars):
    sprites = layout['sprites']
    pairs = []
    for sidecar in sorted(set(sidecars)):
        if not sidecar.endswith('_h'):
            continue
        if sidecar[:-2] not in sprites:
            raise ValueError(f'No diffuse sprite in block atlas for {sidecar}')
        if sidecar not in sprites:
            raise ValueError(f'No height sprite in block atlas for {sidecar}')
        diffuse, height = sprite_rect(sprites[sidecar[:-2]]), sprite_rect(sprites[sidecar])
        if diffuse[2:] != height[2:]:
            raise ValueError(f'Height sprite frame dimensions differ from diffuse: {sidecar}')
        pairs.append((diffuse, height))
    return pairs


def build_table(layout, pairs, signature):
    width, height = layout['width'], layout['height']
    columns, rows = (width + CELL - 1) // CELL, (height + CELL - 1) // CELL
    table_rect = sprite_rect(layout['sprites'][TABLE_SPRITE])
    atlas_signature = sha256(signature).digest()[:6]
    words = [int.from_bytes(atlas_signature[i:i + 3], 'big') for i in (0, 3)]
    words.extend([0] * (columns * rows))
    cells = defaultdict(list)
    for diffuse, heightmap in sorted(pairs):
        x, y, w, h = diffuse
        record = len(words)
        packed = struct.pack('>6H', *diffuse, *heightmap[:2])
        words.extend(int.from_bytes(packed[i:i + 3], 'big') for i in range(0, 12, 3))
        for row in range(y // CELL, (y + h - 1) // CELL + 1):
            for column in range(x // CELL, (x + w - 1) // CELL + 1):
                cells[2 + row * columns + column].append(record)
    lists = {}
    for cell, records in sorted(cells.items()):
        if len(records) == 1:
            words[cell] = records[0]
            continue
        key = tuple(records)
        if key not in lists:
            lists[key] = len(words)
            words.extend((*records, 0))
        words[cell] = MULTIPLE | lists[key]
    if len(words) >= MULTIPLE:
        raise ValueError('Height lookup exceeds its address range')
    return dict(words=words, columns=columns, rect=table_rect,
                atlas=(width, height), mip=layout['effective_mip'])


class PackStack:
    def __init__(self, directories, archives):
        self.packs = []
        for path in directories:
            if path.is_dir():
                names = {file.relative_to(path).as_posix() for file in (path / 'assets').rglob('*') if file.is_file()}
                self.packs.append((names, lambda name, folder=path: (folder / name).read_bytes()))
            else:
                archive = archives.enter_context(ZipFile(path))
                self.packs.append((set(archive.namelist()), archive.read))

    def read(self, name):
        for names, read in reversed(self.packs):
            if name in names:
                return read(name)
        return None

    def height_inputs(self):
        return sorted({name for names, _ in self.packs[1:] for name in names
                       if name.startswith('assets/') and '/textures/block/' in name
                       and name.endswith('_h.png')})


def height_metadata(stack, inputs):
    overlay = {}
    for name in inputs:
        diffuse = name.removesuffix('_h.png') + '.png'
        raw_diffuse = stack.read(diffuse)
        if raw_diffuse is None:
            raise ValueError(f'No source diffuse texture: {diffuse}')
        with Image.open(BytesIO(stack.read(name))) as heightmap, Image.open(BytesIO(raw_diffuse)) as color:
            if heightmap.format != 'PNG' or heightmap.size != color.size:
                raise ValueError(f'Height map must be PNG with the same dimensions as {diffuse}')
            red, green, blue = heightmap.convert('RGB').split()
            if ImageChops.difference(red, green).getbbox() or ImageChops.difference(red, blue).getbbox():
                raise ValueError(f'Height map must be grayscale: {name}')
        metadata = json.loads(stack.read(diffuse + '.mcmeta') or '{}')
        if 'animation' in metadata or stack.read(name + '.mcmeta') is not None:
            overlay[name + '.mcmeta'] = json.dumps(
                {'animation': metadata['animation']} if 'animation' in metadata else {}).encode()
    return overlay


def write_png(image):
    output = BytesIO()
    image.save(output, format='PNG')
    return output.getvalue()


def pack_metadata():
    return json.dumps({'pack': {'description': 'Chroma height atlas lookup',
                               'min_format': [104, 0], 'max_format': [104, 0]}}).encode()


def save_zip(path, files):
    with ZipFile(path, 'w', ZIP_DEFLATED) as archive:
        for name, data in sorted(files.items()):
            archive.writestr(name, data)


def encode_glsl(table):
    x, y, size, _ = table['rect']
    width, height = table['atlas']
    signature1, signature2 = table['words'][:2]
    return f"""#define CHROMA_HEIGHT_ATLAS_AVAILABLE 1
const ivec2 CHROMA_HEIGHT_ATLAS_SIZE = ivec2({width}, {height});
const ivec2 CHROMA_HEIGHT_TABLE_ORIGIN = ivec2({x}, {y});
const int CHROMA_HEIGHT_TABLE_WIDTH = {size};
const int CHROMA_HEIGHT_TABLE_LENGTH = {len(table['words'])};
const int CHROMA_HEIGHT_COLUMNS = {table['columns']};
const int CHROMA_HEIGHT_MIP = {table['mip']};
const uvec2 CHROMA_HEIGHT_SIGNATURE = uvec2({signature1}u, {signature2}u);
""".encode()


def compile_overlay(client, packs, mip, output, *, metadata_path, prism,
                    max_atlas_size=32768, anisotropy_bit=0):
    if output.suffix.lower() != '.zip':
        raise ValueError('The height overlay output must be a resource-pack ZIP')
    if output.resolve() in {path.resolve() for path in (client, *packs)}:
        raise ValueError('Output must be separate from both the client and input packs')
    with ExitStack() as stack:
        resources = PackStack([client, *packs], stack)
        inputs = resources.height_inputs()
        if not inputs:
            raise ValueError('Supply a resource pack with at least one textures/block/*_h.png')
        files = height_metadata(resources, inputs)
    sidecars = [name.split('/')[1] + ':' + name.split('/textures/', 1)[1].removesuffix('.png') for name in inputs]
    files['pack.mcmeta'] = pack_metadata()
    output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix='chroma-height-', dir=output.parent) as temporary:
        scratch = Path(temporary)
        candidate = scratch / 'height-lookup.zip'
        layout_file = scratch / 'layout.json'
        for size in (128, 256, 512, 1024, 2048):
            files[TABLE_PNG] = write_png(Image.new('RGB', (size, size)))
            save_zip(candidate, files)
            extract(client, [*packs, candidate], mip, max_atlas_size, layout_file,
                    metadata_path=metadata_path, prism=prism, anisotropy_bit=anisotropy_bit)
            layout = json.loads(layout_file.read_text(encoding='utf-8'))
            pairs = sprite_pairs(layout, sidecars)
            signature = json.dumps((layout, pairs), sort_keys=True).encode()
            table = build_table(layout, pairs, signature)
            if len(table['words']) <= size * size:
                break
        else:
            raise ValueError('This atlas and set of height maps require a larger lookup table')
        payload = b''.join(word.to_bytes(3, 'big') for word in table['words'])
        files[TABLE_PNG] = write_png(Image.frombytes('RGB', (size, size), payload.ljust(3 * size * size, b'\0')))
        files[TABLE_INCLUDE] = encode_glsl(table)
        save_zip(candidate, files)
        candidate.replace(output)
    return {'maps': len(pairs), 'atlas_size': list(table['atlas']),
            'effective_mip': table['mip'], 'lookup_size': size, 'output': str(output)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--client-jar', type=Path, required=True)
    parser.add_argument('--pack', type=Path, action='append', required=True,
                        help='Active pack folder or ZIP, ordered from lowest priority to highest')
    parser.add_argument('--client-metadata', type=Path, help='Official Minecraft 26.4.1 version JSON')
    parser.add_argument('--prism', type=Path, default=PRISM, help='Prism Launcher root with Java and libraries')
    parser.add_argument('--mip', type=int, choices=range(5), default=4)
    parser.add_argument('--anisotropy-bit', type=int, choices=range(5), default=0,
                        help='maxAnisotropyBit with anisotropic filtering enabled, otherwise 0')
    parser.add_argument('--max-atlas-size', type=int, default=32768, help='GPU maximum 2D texture size')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    metadata = args.client_metadata
    if metadata is None:
        candidates = [args.client_jar.with_suffix('.json'), AUDIT / f'minecraft-{VERSION}.json',
                      Path(os.environ.get('APPDATA', '.')) / f'.minecraft/versions/{VERSION}/{VERSION}.json']
        metadata = next((path for path in candidates if path.is_file()), None)
    if metadata is None:
        parser.error('Supply the official Minecraft 26.4.1 metadata with --client-metadata')
    if args.max_atlas_size <= 0:
        parser.error('--max-atlas-size must be positive')
    print(json.dumps(compile_overlay(args.client_jar, args.pack, args.mip, args.output,
                                     metadata_path=metadata, prism=args.prism,
                                     max_atlas_size=args.max_atlas_size, anisotropy_bit=args.anisotropy_bit)))


if __name__ == '__main__':
    main()
