"""Build Chroma 26.4.1 from the checked shaders and local game resources."""
from argparse import ArgumentParser
from hashlib import sha1, sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from check_native import AUDIT, PRISM, VERSION
from build_vanilla_heights import build_author_pack

ROOT = Path(__file__).resolve().parents[1]
NAME = 'Chroma-26.4.1.zip'
CLIENT = 'c51ee711a01fe08367403248f57ab6be85b372ac'
TOOLS = ('height_atlas.py', 'height_atlas_layout.py', 'HeightAtlasLayout.java',
         'check_native.py', 'build_vanilla_heights.py')


def source_files():
    paths = [ROOT / name for name in ('pack.mcmeta', 'README.md', 'LICENSE')]
    paths.extend(ROOT / 'tools' / name for name in TOOLS)
    paths.extend(p for p in (ROOT / 'assets').rglob('*') if p.is_file())
    if (ROOT / 'pack.png').is_file():
        paths.append(ROOT / 'pack.png')
    for path in paths:
        if path.is_symlink() or not path.resolve().is_relative_to(ROOT):
            raise ValueError(path)
        content = path.read_bytes()
        if path.suffix in ('.glsl', '.fsh', '.vsh', '.json', '.mcmeta', '.py', '.java', '.md') or path.name == 'LICENSE':
            content = content.replace(b'\r\n', b'\n')
        yield path.relative_to(ROOT).as_posix(), content


def assemble(files):
    data = BytesIO()
    with ZipFile(data, 'w') as archive:
        for key, content in sorted(files.items()):
            entry = ZipInfo(key, (2027, 1, 1, 0, 0, 0))
            entry.create_system = 0
            archive.writestr(entry, content, ZIP_DEFLATED, compresslevel=5)
    data.seek(0)
    with ZipFile(data) as test:
        if test.testzip() or sorted(test.namelist()) != sorted(files):
            raise ValueError('ZIP validation failed')
    return data.getvalue()


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--client-jar', type=Path, help='Official Minecraft 26.4.1 client JAR')
    parser.add_argument('--client-metadata', type=Path, help='Official Minecraft 26.4.1 version JSON')
    parser.add_argument('--prism', type=Path, default=PRISM, help='Prism Launcher directory')
    parser.add_argument('--output', type=Path, default=ROOT / 'dist' / NAME)
    parser.add_argument('--vanilla-heights', action='store_true', help='Included by default')
    parser.add_argument('--mip', type=int, choices=range(5), default=4)
    parser.add_argument('--anisotropy-bit', type=int, choices=range(5), default=0)
    args = parser.parse_args()
    client = (args.client_jar or args.prism / f'libraries/com/mojang/minecraft/{VERSION}/minecraft-{VERSION}-client.jar').resolve()
    if not client.is_file() or sha1(client.read_bytes()).hexdigest() != CLIENT:
        parser.error('Expected the official Minecraft Java 26.4.1 client. Set --client-jar.')
    dest = args.output.resolve()
    if dest.suffix.lower() != '.zip' or dest.is_relative_to(ROOT / 'assets'):
        parser.error('Choose a ZIP path outside the assets tree.')
    files = dict(source_files())
    dest.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix='chroma-build-', dir=dest.parent) as tmp:
        heights = Path(tmp) / 'heights.zip'
        info = build_author_pack(client, heights)
        if (info['generated'], info['animations']) != (1236, 51):
            raise ValueError(info)
        with ZipFile(heights) as height_zip:
            for name in height_zip.namelist():
                if name == 'pack.mcmeta':
                    continue
                data = height_zip.read(name)
                if name.endswith('.mcmeta'):
                    data = json.dumps(json.loads(data)).encode()
                files[name] = data
        # At mip 4 the two calibrated layouts share one lookup. Keep the
        # existing native single-layout generator for other sampler settings.
        if args.mip != 4 or args.anisotropy_bit:
            from height_atlas import compile_overlay
            base, lookup = Path(tmp) / 'base.zip', Path(tmp) / 'lookup.zip'
            base.write_bytes(assemble(files))
            compile_overlay(client, [base], args.mip, lookup,
                            metadata_path=args.client_metadata or AUDIT / f'minecraft-{VERSION}.json',
                            prism=args.prism, anisotropy_bit=args.anisotropy_bit)
            with ZipFile(lookup) as overlay:
                files.update((k, overlay.read(k)) for k in overlay.namelist() if k != 'pack.mcmeta')
        payload = assemble(files)
        temp = Path(tmp) / NAME
        temp.write_bytes(payload)
        temp.replace(dest)
    digest = sha256(payload).hexdigest()
    dest.with_suffix('.zip.sha256').write_text(f'{digest}  {dest.name}\n', encoding='ascii')
    manifest = {k: sha256(v).hexdigest() for k, v in sorted(files.items())}
    dest.with_suffix('.manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'zip': str(dest), 'files': len(files), 'sha256': digest}))


if __name__ == '__main__':
    main()
