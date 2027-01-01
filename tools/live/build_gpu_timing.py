"""Compile and CPU-test Chroma GPU timing against an exact Mojang client JAR."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import zipfile

LIVE = Path(__file__).resolve().parent
sys.path.insert(0, str(LIVE.parent))
from check_native import AUDIT, PRISM, VERSION, argvalue, library_paths


def invoke(java, work, command, values):
    argfile = work / f'{command}.args'
    argfile.write_text('\n'.join(map(argvalue, values)) + '\n', encoding='utf-8')
    subprocess.run([str(java / f'{command}.exe'), '@' + str(argfile)], cwd=work, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prism', type=Path, default=PRISM)
    parser.add_argument('--client-jar', type=Path)
    parser.add_argument('--client-metadata', type=Path, default=AUDIT / f'minecraft-{VERSION}.json')
    args = parser.parse_args()

    metadata = args.client_metadata.resolve()
    meta = json.loads(metadata.read_text(encoding='utf-8'))
    installed = args.prism / f'libraries/com/mojang/minecraft/{VERSION}/minecraft-{VERSION}-client.jar'
    cached = metadata.parent / f'minecraft-{VERSION}-client.jar'
    client = (args.client_jar or (installed if installed.is_file() else cached)).resolve()
    with client.open('rb') as stream:
        checksum = hashlib.file_digest(stream, 'sha1').hexdigest()
    if meta.get('id') != VERSION or checksum != meta['downloads']['client']['sha1']:
        raise ValueError(f'Client checksum does not match the Mojang {VERSION} metadata: {client}')

    work = AUDIT / 'gpu-pass-timing-build'
    classes = work / 'classes'
    classes.mkdir(parents=True, exist_ok=True)
    libraries = [classes, client, *library_paths(args.prism, meta, metadata.parent)]
    java = (args.prism / 'java' / meta['javaVersion']['component'] / 'bin').resolve()
    cp = os.pathsep.join(map(str, libraries))
    sources = [LIVE / name for name in ('gpu_ChromaPassTiming.java', 'gpu_ChromaPassTimingTest.java', 'AttachChromaProbe.java')]
    invoke(java, work, 'javac', ['--release', '17', '-encoding', 'UTF-8', '-cp', cp, '-d', classes, *sources])
    invoke(java, work, 'java', ['-cp', cp, 'gpu_ChromaPassTimingTest'])

    jar = AUDIT / 'gpu-chroma-pass-timing.jar'
    with zipfile.ZipFile(jar, 'w', zipfile.ZIP_DEFLATED) as archive:
        archive.writestr('META-INF/MANIFEST.MF', 'Manifest-Version: 1.0\nAgent-Class: gpu_ChromaPassTiming\n\n')
        for path in sorted(classes.glob('gpu_ChromaPassTiming*.class')):
            if not path.name.startswith('gpu_ChromaPassTimingTest'):
                archive.write(path, path.name)
    print(f'Built {jar} against Minecraft {VERSION}. CPU tests only.')


if __name__ == '__main__':
    main()
