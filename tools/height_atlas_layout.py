"""Export native Minecraft 26.4.1 block-atlas sprite coordinates without launching the client."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

from check_native import AUDIT, PRISM, VERSION, argvalue, library_paths

JAVA_SOURCE = Path(__file__).with_name('HeightAtlasLayout.java')


def image_native_library(prism, metadata, metadata_dir):
    suffix = 'natives-windows-arm64' if platform.machine().lower() == 'arm64' else 'natives-windows'
    for entry in metadata['libraries']:
        artifact = entry.get('downloads', {}).get('artifact')
        if not artifact:
            continue
        group, name, version, *classifier = entry['name'].split(':')
        if (group, name, classifier) != ('org.lwjgl', 'lwjgl-stb', [suffix]):
            continue
        path = Path(artifact['path'])
        prism_name = f'{name}-{suffix}'
        candidates = (
            prism / 'libraries' / path,
            metadata_dir / 'libraries' / path,
            prism / 'libraries' / 'org/lwjgl' / prism_name / version / f'{prism_name}-{version}.jar',
        )
        installed = next((p for p in candidates if p.is_file()), None)
        if installed is not None:
            return installed.resolve()
        raise FileNotFoundError(f'Missing native image library: {artifact["url"]}')
    raise ValueError(f'Minecraft metadata is missing the image library for {suffix}')


def run_java(binary, work, arguments):
    argfile = work / f'{binary.stem}.args'
    argfile.write_text('\n'.join(map(argvalue, arguments)) + '\n', encoding='utf-8')
    result = subprocess.run([str(binary), '@' + str(argfile)], cwd=work,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.stdout:
        print(result.stdout.decode('utf-8', errors='replace'), end='', file=sys.stderr)
    result.check_returncode()


def extract(client, packs, mip, max_atlas_size, output, *, metadata_path, prism, anisotropy_bit=0):
    metadata_path = metadata_path.resolve()
    client = client.resolve()
    output = output.resolve()
    metadata = json.loads(metadata_path.read_text(encoding='utf-8'))
    if metadata.get('id') != VERSION:
        raise ValueError(f'Expected official Minecraft {VERSION} client metadata: {metadata_path}')
    with client.open('rb') as stream:
        checksum = hashlib.file_digest(stream, 'sha1').hexdigest()
    if checksum != metadata['downloads']['client']['sha1']:
        raise ValueError(f'Client JAR does not match official Minecraft {VERSION} metadata: {client}')
    packs = [p.resolve(strict=True) for p in packs]
    if output == client or output == metadata_path or output in packs:
        raise ValueError('Output must be separate from the input JAR, metadata and pack files')

    prism = prism.resolve()
    libraries = list(library_paths(prism, metadata, metadata_path.parent))
    libraries.append(image_native_library(prism, metadata, metadata_path.parent))
    java_bin = prism / 'java' / metadata['javaVersion']['component'] / 'bin'
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.height-atlas-', dir=output.parent) as temp:
        work = Path(temp)
        staged = work / 'layout.json'
        classpath = os.pathsep.join(map(str, [client, work, *libraries]))
        run_java(java_bin / 'javac.exe', work, [
            '-encoding', 'UTF-8', '-cp', classpath, '-d', work, JAVA_SOURCE.resolve(),
        ])
        run_java(java_bin / 'java.exe', work, [
            '--enable-native-access=ALL-UNNAMED', '-cp', classpath, 'HeightAtlasLayout',
            client, mip, max_atlas_size, anisotropy_bit, staged, *packs,
        ])
        staged.replace(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--client-jar', type=Path, required=True)
    parser.add_argument('--client-metadata', type=Path, default=AUDIT / f'minecraft-{VERSION}.json')
    parser.add_argument('--prism', type=Path, default=PRISM)
    parser.add_argument('--pack', type=Path, action='append', default=[],
                        help='Resource pack directory or ZIP. Repeat from lowest to highest priority, above vanilla.')
    parser.add_argument('--mip', type=int, choices=range(5), default=4)
    parser.add_argument('--max-atlas-size', type=int, default=32768,
                        help='Maximum 2D texture size on the target GPU (default: 32768).')
    parser.add_argument('--anisotropy-bit', type=int, choices=range(5), default=0,
                        help='Target maxAnisotropyBit for anisotropic filtering, or 0 for other filters.')
    parser.add_argument('--output', type=Path, required=True, help='JSON sprite image origins and frame dimensions.')
    args = parser.parse_args()
    if args.max_atlas_size <= 0:
        parser.error('--max-atlas-size must be positive')
    extract(args.client_jar, args.pack, args.mip, args.max_atlas_size, args.output,
            metadata_path=args.client_metadata, prism=args.prism, anisotropy_bit=args.anisotropy_bit)


if __name__ == '__main__':
    main()
