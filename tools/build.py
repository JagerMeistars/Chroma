"""Build a resource-pack ZIP with pack.mcmeta at its root (Python standard library)."""
import argparse
from pathlib import Path
import hashlib
import json
from tempfile import TemporaryDirectory
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def pack_files():
    files = [ROOT / 'pack.mcmeta', ROOT / 'README.md', ROOT / 'LICENSE']
    if (ROOT / 'pack.png').exists():
        files.append(ROOT / 'pack.png')
    files.extend(p for p in (ROOT / 'assets').rglob('*') if p.is_file())
    # Player-facing files only; development reports remain in the repository.
    files.extend(ROOT / 'docs' / name for name in (
        'README.en.md', 'README.ru.md', 'examples.mcfunction', 'examples-128.mcfunction'))
    files.extend(ROOT / 'tools' / name for name in (
        'height_atlas.py', 'height_atlas_layout.py', 'HeightAtlasLayout.java',
        'check_native.py', 'build_vanilla_heights.py'))
    files.extend(p for p in (ROOT / 'sodium-adapter-licenses').rglob('*') if p.is_file())
    return sorted(files)


def bundle_height_pack(base, heights, lookup, output):
    from height_atlas import TABLE_INCLUDE, TABLE_PNG, save_zip

    if output.resolve() in {path.resolve() for path in (base, heights, lookup)}:
        raise ValueError('Choose an output separate from the input packs')
    with zipfile.ZipFile(base) as archive:
        contents = {name: archive.read(name) for name in archive.namelist() if not name.endswith('/')}
    if any(name.startswith('assets/minecraft/textures/') and not name.endswith(('_h.png', '_h.png.mcmeta'))
           for name in contents):
        raise ValueError('Base pack contains diffuse texture overrides')
    with zipfile.ZipFile(heights) as archive:
        for name in archive.namelist():
            if name == 'pack.mcmeta' or name.endswith('/'):
                continue
            if not name.endswith(('_h.png', '_h.png.mcmeta')):
                raise ValueError(f'Height source must contain no diffuse assets: {name}')
            contents[name] = archive.read(name)
    with zipfile.ZipFile(lookup) as archive:
        for name in archive.namelist():
            if name != 'pack.mcmeta' and not name.endswith('/'):
                if name not in (TABLE_INCLUDE, TABLE_PNG) and not name.endswith('_h.png.mcmeta'):
                    raise ValueError(f'Unexpected lookup asset: {name}')
                contents[name] = archive.read(name)
    if TABLE_PNG not in contents or b'CHROMA_HEIGHT_ATLAS_AVAILABLE 1' not in contents.get(TABLE_INCLUDE, b''):
        raise ValueError('Expected a calibrated height atlas lookup')
    readme = contents['README.md'].decode('utf-8').rstrip()
    readme = readme.replace('](docs/', '](https://github.com/JagerMeistars/Chroma/blob/26.4/docs/')
    readme = readme.replace('](LICENSE)', '](#chroma-license)')
    sodium_license = 'sodium-adapter-licenses/LICENSE.md'
    readme = readme.replace(f']({sodium_license})', '](#sodium-adapter-license)')
    for title, name in (('Chroma license', 'LICENSE'), ('Sodium adapter license', sodium_license)):
        license_text = contents[name].decode('utf-8').rstrip()
        readme += f'\n\n## {title}\n\n```text\n{license_text}\n```'
    contents['README.md'] = (readme + '\n').encode('utf-8')
    omitted = {'docs', 'sodium-adapter-licenses', 'LICENSE'}
    contents = {name: data for name, data in contents.items() if name.split('/')[0] not in omitted}
    metadata = json.loads(contents['pack.mcmeta'])
    metadata['pack']['description'] = 'Chroma 26.4'
    contents['pack.mcmeta'] = json.dumps(metadata, ensure_ascii=False).encode()
    output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix='chroma-height-bundle-', dir=output.parent) as scratch:
        archive = Path(scratch) / 'full-height.zip'
        save_zip(archive, contents)
        archive.replace(output)


def build_base():
    # Release exactly the checked source pack, including its post-effect chain.
    # Legacy scene generators are opt-in tools, not part of normal packaging.
    out = ROOT / 'dist' / 'Chroma-26.4.zip'
    out.parent.mkdir(exist_ok=True)
    files = pack_files()
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in files:
            archive.write(path, path.relative_to(ROOT).as_posix())
    manifest = {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in files}
    (out.parent / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    checksum = hashlib.sha256(out.read_bytes()).hexdigest()
    out.with_suffix('.zip.sha256').write_text(f'{checksum}  {out.name}\n', encoding='ascii')
    print(json.dumps({'zip': str(out), 'files': len(files), 'bytes': out.stat().st_size, 'sha256': checksum}))
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vanilla-heights', action='store_true',
                        help='Build the release ZIP with vanilla block height maps and a calibrated lookup')
    parser.add_argument('--client-jar', type=Path, help='Official Minecraft 26.4 JAR for height generation')
    parser.add_argument('--client-metadata', type=Path, help='Official Minecraft 26.4 version JSON')
    parser.add_argument('--prism', type=Path, help='Prism Launcher directory')
    parser.add_argument('--mip', type=int, choices=range(5), default=4)
    parser.add_argument('--anisotropy-bit', type=int, choices=range(5), default=0)
    args = parser.parse_args()
    if args.vanilla_heights and args.client_jar is None:
        parser.error('--vanilla-heights requires --client-jar')
    base = build_base()
    if not args.vanilla_heights:
        return

    from build_vanilla_heights import build_author_pack
    from check_native import AUDIT, PRISM, VERSION
    from height_atlas import compile_overlay

    metadata = args.client_metadata or AUDIT / f'minecraft-{VERSION}.json'
    if args.client_metadata is None and args.client_jar.with_suffix('.json').is_file():
        metadata = args.client_jar.with_suffix('.json')
    output = base.parent / 'release-26.4' / base.name
    report = AUDIT / 'full-height-author.json'
    with TemporaryDirectory(prefix='chroma-full-height-', dir=base.parent) as scratch:
        heights, lookup = (Path(scratch) / name for name in ('height-maps.zip', 'height-lookup.zip'))
        build_author_pack(args.client_jar, heights, report=report)
        summary = compile_overlay(args.client_jar, [base, heights], args.mip, lookup,
                                  metadata_path=metadata, prism=args.prism or PRISM,
                                  anisotropy_bit=args.anisotropy_bit)
        bundle_height_pack(base, heights, lookup, output)
    checksum = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_name('SHA256SUMS.txt').write_text(f'{checksum}  {output.name}\n', encoding='ascii')
    summary.update(output=str(output), bytes=output.stat().st_size, sha256=checksum)
    print(json.dumps(summary))


if __name__ == '__main__':
    main()
