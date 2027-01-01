"""Validate the exact Minecraft 26.4.1 resources through its offline Vulkan compiler.

The Mojang version JSON supplies the client checksum and matching Java libraries.
The check saves Vulkan SPIR-V and game command-parse results under audit/native.
"""
from pathlib import Path
import argparse
import hashlib
import json
import os
import platform
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = '26.4.1'
AUDIT = ROOT / 'audit'
PRISM = Path(os.environ.get('APPDATA', '.')) / 'PrismLauncher'


def find_sodium_jar(prism, explicit=None):
    candidates = [explicit] if explicit else sorted({
        *(AUDIT.glob('sodium-fabric-*+mc26.4.jar')),
        *(prism / 'instances/26.4.1/minecraft/mods').glob('sodium*.jar'),
    })
    matches = []
    for candidate in candidates:
        if not candidate.is_file():
            continue
        with zipfile.ZipFile(candidate) as archive:
            if 'assets/sodium/shaders/include/globals.glsl' in archive.namelist():
                matches.append(candidate.resolve())
    if len(matches) != 1:
        raise ValueError('Expected one Sodium 0.9.4 for Minecraft 26.4 JAR. Select it with --sodium-jar.')
    return matches[0]


def library_paths(prism, meta, metadata_dir):
    native_suffix = 'natives-windows-arm64' if platform.machine().lower() == 'arm64' else 'natives-windows'
    native_compiler = {'lwjgl', 'lwjgl-shaderc', 'lwjgl-spvc', 'jtracy'}
    for entry in meta['libraries']:
        artifact = entry.get('downloads', {}).get('artifact')
        if not artifact:
            continue
        group, name, version, *classifier = entry['name'].split(':')
        if classifier and (classifier != [native_suffix] or name not in native_compiler):
            continue
        rules = entry.get('rules')
        if rules and not any(rule['action'] == 'allow' and rule.get('os', {}).get('name', 'windows') == 'windows' for rule in rules):
            continue
        path = Path(artifact['path'])
        candidates = [prism / 'libraries' / path, metadata_dir / 'libraries' / path]
        if classifier and group in {'org.lwjgl', 'com.mojang'}:
            # Prism stores some classifiers as separate artifact names.
            prism_name = f'{name}-{classifier[0]}'
            candidates.append(prism / 'libraries' / Path(*group.split('.')) / prism_name / version / f'{prism_name}-{version}.jar')
        installed = next((p for p in candidates if p.is_file()), None)
        if installed is None:
            raise FileNotFoundError(f'Missing library {entry["name"]}: {artifact["url"]}')
        yield installed.resolve()


def argvalue(value):
    return '"' + str(value).replace('\\', '/').replace('"', '\\"') + '"'


def invoke(binary, argfile, arguments, log):
    argfile.write_text('\n'.join(map(argvalue, arguments)) + '\n', encoding='utf-8')
    work = argfile.parent / f'{argfile.stem}-work'
    work.mkdir(exist_ok=True)
    result = subprocess.run([str(binary), '@' + str(argfile)], cwd=work,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = result.stdout.decode('utf-8', errors='replace')
    log.write_text(output, encoding='utf-8')
    print(output, end='')
    result.check_returncode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prism', type=Path, default=PRISM)
    parser.add_argument('--client-jar', type=Path)
    parser.add_argument('--client-metadata', type=Path, default=AUDIT / f'minecraft-{VERSION}.json')
    parser.add_argument('--pack', type=Path, help='Validate an existing pack ZIP instead of source assets')
    parser.add_argument('--sodium-jar', type=Path)
    parser.add_argument('--vulkan', action='store_true', help='Vulkan validation is the default')
    args = parser.parse_args()
    sys.stdout.reconfigure(errors='backslashreplace')

    metadata = args.client_metadata.resolve()
    meta = json.loads(metadata.read_text(encoding='utf-8'))
    installed_jar = args.prism / f'libraries/com/mojang/minecraft/{VERSION}/minecraft-{VERSION}-client.jar'
    audit_jar = metadata.parent / f'minecraft-{VERSION}-client.jar'
    jar = (args.client_jar or (installed_jar if installed_jar.is_file() else audit_jar)).resolve()
    with jar.open('rb') as stream:
        sha1 = hashlib.file_digest(stream, 'sha1').hexdigest()
    if meta.get('id') != VERSION or sha1 != meta['downloads']['client']['sha1']:
        raise ValueError(f'Client checksum does not match the Mojang {VERSION} metadata: {jar}')

    report = AUDIT / 'native'
    classes = report / 'classes'
    classes.mkdir(exist_ok=True, parents=True)
    stages = Path(tempfile.mkdtemp(prefix='spirv-', dir=report))
    print(f'Vulkan SPIR-V: {stages}')
    archive = args.pack.resolve() if args.pack else report / 'candidate.zip'
    if not args.pack:
        with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as pack:
            pack.write(ROOT / 'pack.mcmeta', 'pack.mcmeta')
            for path in sorted((ROOT / 'assets').rglob('*')):
                if path.is_file():
                    pack.write(path, path.relative_to(ROOT).as_posix())
    with zipfile.ZipFile(archive) as pack:
        needs_sodium = any(name.startswith('assets/sodium/') for name in pack.namelist())

    java = args.prism / 'java' / meta['javaVersion']['component'] / 'bin'
    libraries = [jar, classes, *library_paths(args.prism, meta, metadata.parent)]
    tools = ROOT / 'tools'
    sources = [tools / 'ValidatePack.java', tools / 'CheckExamples.java']
    sodium = None
    if needs_sodium:
        sodium = find_sodium_jar(args.prism, args.sodium_jar)
        libraries.append(sodium)
        sources.append(tools / 'SodiumShaderCheck.java')
    classpath = os.pathsep.join(map(str, libraries))
    invoke(java / 'javac.exe', report / 'javac.args',
           ['-encoding', 'UTF-8', '-cp', classpath, '-d', classes, *sources], report / 'javac.log')
    runtime = ['--enable-native-access=ALL-UNNAMED', '-Xmx2G', '-Dorg.lwjgl.system.stackSize=1024', '-cp', classpath]

    def run(name, *values):
        invoke(java / 'java.exe', report / f'{name}.args',
               [*runtime, name, *values], report / f'{name}.log')

    # Run independently so a shader failure still leaves the command report.
    failed = []
    checks = [
        ('CheckExamples', [ROOT, report / 'examples-validation.json']),
        ('ValidatePack', [archive, jar, stages / 'vanilla']),
    ]
    if sodium:
        checks.append(('SodiumShaderCheck', [archive, jar, sodium, stages / 'sodium']))
    for name, values in checks:
        try:
            run(name, *values)
        except subprocess.CalledProcessError:
            failed.append(name)
    if failed:
        raise SystemExit(f'Validation failed: {", ".join(failed)}')


if __name__ == '__main__':
    main()
