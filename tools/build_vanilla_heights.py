"""Generate a Minecraft 26.4.1 resource pack containing only block height maps."""
from argparse import ArgumentParser
from collections import Counter
from hashlib import file_digest
from io import BytesIO
import json
from pathlib import Path, PurePosixPath
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

import numpy as np
from PIL import Image

VERSION = '26.4.1'
DEFAULT_STRENGTH = 0.85
BLOCKS = 'assets/minecraft/textures/block/'
REC709 = np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def frame_size(size, animation):
    width, height = size
    if animation is None:
        return size
    if 'width' in animation:
        frame_width, frame_height = animation['width'], animation.get('height', height)
    elif 'height' in animation:
        frame_width, frame_height = width, animation['height']
    else:
        frame_width = frame_height = min(size)
    if (type(frame_width) is not int or type(frame_height) is not int
            or frame_width <= 0 or frame_height <= 0
            or width % frame_width or height % frame_height):
        raise ValueError(f'Invalid animation frame {frame_width}×{frame_height} for {width}×{height}')
    return frame_width, frame_height


def relief_source(rgb):
    srgb = rgb.astype(np.float32) / 255.0
    linear = np.where(srgb <= 0.04045, srgb / 12.92, np.power((srgb + 0.055) / 1.055, 2.4))
    # Compress the diffuse highlights before blending intensity estimates.
    # The equally weighted estimate keeps a saturated hue change from turning
    # into as much apparent relief as it would with weighted luminance alone.
    values = np.log1p(4.0 * linear) / np.log(5.0)
    return 0.25 * (values @ REC709) + 0.75 * values.mean(axis=-1)


def cardinal_sum(pixels):
    padded = np.pad(pixels, 1, mode='edge')
    return (padded[1:-1, :-2] + padded[1:-1, 2:]
            + padded[:-2, 1:-1] + padded[2:, 1:-1])


def height_map(rgba, animation=None, strength=DEFAULT_STRENGTH):
    """Return a linear L/LA height field or the reason the diffuse is unsuitable."""
    if not np.isfinite(strength) or not 0.0 < strength <= 2.0:
        raise ValueError('Strength must be finite and in (0, 2]')
    alpha = rgba[..., 3]
    if np.any((alpha > 0) & (alpha < 255)):
        return None, 'translucent'
    visible = alpha == 255
    if not np.any(visible):
        return None, 'empty'

    height, width = alpha.shape
    frame_width, frame_height = frame_size((width, height), animation)
    light = relief_source(rgba[..., :3])
    centre = float(light[visible].mean())
    result = np.full(alpha.shape, 128, dtype=np.uint8)
    spatial_relief = False
    for y in range(0, height, frame_height):
        for x in range(0, width, frame_width):
            frame = np.s_[y:y + frame_height, x:x + frame_width]
            occupied = visible[frame]
            if not np.any(occupied):
                continue
            source = light[frame]
            coverage = occupied.astype(np.float32)
            adjacent = cardinal_sum(coverage)
            blur = (cardinal_sum(source * coverage) + 4.0 * source * coverage) / np.maximum(
                adjacent + 4.0 * coverage, 1.0)
            # Use one centre and gain across all animation frames. Only the
            # local filter is evaluated within a frame and its opaque mask.
            relief = 0.34 * (source - centre) + 0.60 * (source - blur)
            values = 0.5 + np.clip(relief * strength, -0.32, 0.32)
            height_bytes = np.rint(values * 255.0).astype(np.uint8)
            spatial_relief |= int(np.ptp(height_bytes[occupied])) >= 2
            # The normal shader's gradient can reach one texel into a cutout.
            # Continue the adjacent surface there while retaining zero alpha.
            border_total = cardinal_sum(values * coverage)
            border = np.where(adjacent > 0, border_total / np.maximum(adjacent, 1.0), 0.5)
            result[frame] = np.where(occupied, height_bytes, np.rint(border * 255.0).astype(np.uint8))

    if not spatial_relief:
        return None, 'uniform'
    if np.all(visible):
        return Image.fromarray(result), None
    return Image.fromarray(np.stack((result, alpha), axis=-1)), None


def write_entry(archive, name, data):
    # Fixed ZIP metadata makes the generated content reproducible.
    entry = ZipInfo(name)
    archive.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)


def build_author_pack(client: Path, output: Path, *, strength: float = DEFAULT_STRENGTH,
                      report: Path | None = None) -> dict:
    if not np.isfinite(strength) or not 0.0 < strength <= 2.0:
        raise ValueError('Strength must be finite and in (0, 2]')
    if output.suffix.lower() != '.zip' or output.resolve() == client.resolve():
        raise ValueError('Author pack must be a separate output ZIP')
    if report is not None and report.resolve() in {client.resolve(), output.resolve()}:
        raise ValueError('Report must be separate from the client and output ZIP')
    with client.open('rb') as source:
        source_sha1 = file_digest(source, 'sha1').hexdigest()
    output.parent.mkdir(parents=True, exist_ok=True)
    skipped = {}
    generated = animations = cutouts = frame_texels = 0
    with ZipFile(client) as vanilla:
        version = json.loads(vanilla.read('version.json'))
        fmt = version['pack_version']
        if version['id'] != VERSION or (fmt['resource_major'], fmt['resource_minor']) != (104, 0):
            raise ValueError(f'Expected Minecraft {VERSION} client resources')
        names = set(vanilla.namelist())
        candidate = sorted(name for name in names if name.startswith(BLOCKS) and name.endswith('.png')
                           and not name.endswith('_h.png') and '..' not in PurePosixPath(name).parts)
        handle = NamedTemporaryFile(prefix='chroma-vanilla-height-', suffix='.zip', dir=output.parent, delete=False)
        temporary = Path(handle.name)
        handle.close()
        try:
            with ZipFile(temporary, 'w') as author:
                pack = {'pack': {'description': f'Chroma Vanilla Heights {VERSION}',
                                 'min_format': [104, 0], 'max_format': [104, 0]}}
                write_entry(author, 'pack.mcmeta', json.dumps(pack, indent=2).encode())
                for name in candidate:
                    meta_path = name + '.mcmeta'
                    meta = json.loads(vanilla.read(meta_path)) if meta_path in names else {}
                    animation = meta.get('animation')
                    with Image.open(BytesIO(vanilla.read(name))) as diffuse:
                        rgba = np.asarray(diffuse.convert('RGBA'))
                    image, reason = height_map(rgba, animation, strength)
                    if reason is not None:
                        skipped[name] = reason
                        continue
                    path = name.removesuffix('.png') + '_h.png'
                    with BytesIO() as encoded:
                        image.save(encoded, 'PNG', compress_level=9)
                        write_entry(author, path, encoded.getvalue())
                    if animation is not None:
                        write_entry(author, path + '.mcmeta', json.dumps({'animation': animation}, indent=2).encode())
                        animations += 1
                    generated += 1
                    cutouts += image.mode == 'LA'
                    frame_width, frame_height = frame_size(image.size, animation)
                    frame_texels += frame_width * frame_height
                if generated == 0:
                    raise ValueError('No usable vanilla block height maps were generated')
            temporary.replace(output)
        finally:
            temporary.unlink(missing_ok=True)

    result = {'output': str(output.resolve()), 'minecraft': VERSION, 'source_sha1': source_sha1,
              'strength': strength, 'candidates': len(candidate), 'generated': generated,
              'animations': animations, 'cutouts': cutouts, 'frame_texels': frame_texels,
              'skipped': dict(sorted(Counter(skipped.values()).items()))}
    if report is not None:
        report.parent.mkdir(parents=True, exist_ok=True)
        report.write_text(json.dumps({**result, 'skipped_textures': skipped}, indent=2) + '\n', encoding='utf-8')
    return result


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--client-jar', type=Path, required=True, help='Minecraft 26.4.1 client JAR')
    parser.add_argument('--output', type=Path, required=True, help='Path for the author resource pack ZIP')
    parser.add_argument('--strength', type=float, default=DEFAULT_STRENGTH,
                        help=f'Scale the generated spatial relief (default {DEFAULT_STRENGTH})')
    parser.add_argument('--report', type=Path, help='Write a JSON coverage report including skipped sprite paths')
    args = parser.parse_args()
    try:
        result = build_author_pack(args.client_jar, args.output, strength=args.strength, report=args.report)
    except (OSError, ValueError) as exc:
        parser.exit(1, f'{exc}\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
