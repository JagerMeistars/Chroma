"""Build Chroma 26.4. Experimental builds require an explicit output path."""
from pathlib import Path
import argparse
import hashlib
import json
import zipfile
from build import ROOT, pack_files

CHAIN = 'assets/minecraft/post_effect/end_of_frame.json'
CONFIG = 'assets/chroma/shaders/include/shadow_config.glsl'
DEFAULT_OUTPUT = ROOT / 'dist' / 'Chroma-26.4.zip'


def target_input(name, target, **kwargs):
    return dict(sampler_name=name, target=target, **kwargs)


def render_pass(shader, output, inputs, vertex='chroma:post/shadow_pass'):
    return dict(vertex_shader=vertex, fragment_shader='chroma:post/' + shader,
                inputs=inputs, output=output)


def configure(chain, volume=None):
    chain = json.loads(json.dumps(chain))
    chain['targets'] = {k: v for k, v in chain['targets'].items() if not k.startswith(('voxel','shadow_','surface_normal','vacancy_'))}
    chain['passes'] = [p for p in chain['passes'] if not p['output'].startswith(('voxel','shadow_','surface_normal','vacancy_'))]
    shade = next(p for p in chain['passes'] if p['fragment_shader'] == 'chroma:post/shade')
    shade['inputs'] = [i for i in shade['inputs'] if not i['sampler_name'].startswith(('Voxel','Shadow','Surface'))]
    voxel_inputs=[]
    if volume:
        dims = volume['dims']
        for level, sampler in enumerate(('Voxel', 'VoxelLod1', 'VoxelLod2')):
            name = 'volume' + (f'_lod{level}' if level else '')
            nx, ny, nz = [n >> level for n in dims]
            voxel_inputs.append(dict(sampler_name=sampler,
                location=f'chroma:shadows/{name}', width=nx // 16 * nz, height=ny,
                bilinear=False))
    else:
        chain['targets']['surface_normal'] = {}
        for name, width, height in (('voxel',4096,16384), ('voxel_history',4096,16384),
                ('voxel_meta',8,1), ('voxel_meta_history',8,1),
                ('voxel_lod1',1024,128), ('voxel_lod2',256,64)):
            chain['targets'][name] = dict(width=width, height=height, persistent=True)
        updates = [
            render_pass('surface_normal','surface_normal',[
                target_input('MatDec','matdec'), target_input('Meta','voxel_meta_history'),
                target_input('InDepth','minecraft:main',use_depth_buffer=True),
                target_input('MainColor','minecraft:main'), target_input('Catalog','catalog')],
                vertex='chroma:post/voxel_update'),
            render_pass('vacancy_depth','vacancy_depth',[
                target_input('InDepth','minecraft:main',use_depth_buffer=True),
                target_input('MainColor','minecraft:main'), target_input('Catalog','catalog')]),
            render_pass('voxel_update','voxel',[
                target_input('Prev','voxel_history'), target_input('Meta','voxel_meta_history'),
                target_input('InDepth','minecraft:main',use_depth_buffer=True),
                target_input('SurfaceNormal','surface_normal'),
                target_input('MainColor','minecraft:main'),
                target_input('MatDec','matdec'), target_input('Catalog','catalog'),
                target_input('VacancyDepth','vacancy_depth')], vertex='chroma:post/voxel_phase'),
            render_pass('voxel_meta','voxel_meta',[
                target_input('Meta','voxel_meta_history'), target_input('MatDec','matdec')]),
            render_pass('voxel_lod','voxel_lod1',[
                target_input('In','voxel'), target_input('MatDec','matdec'),
                target_input('Meta','voxel_meta_history')], vertex='chroma:post/voxel_update'),
            render_pass('voxel_lod','voxel_lod2',[
                target_input('In','voxel_lod1'), target_input('MatDec','matdec'),
                target_input('Meta','voxel_meta_history')], vertex='chroma:post/voxel_update'),
        ]
        at = chain['passes'].index(shade)
        chain['passes'][at:at] = updates
        for sampler, target in (('Voxel','voxel'), ('VoxelLod1','voxel_lod1'), ('VoxelLod2','voxel_lod2')):
            voxel_inputs.append(target_input(sampler,target))
        at = len(chain['passes']) - 1
        chain['passes'][at:at] = [
            render_pass('voxel_history','voxel_history',[
                target_input('In','voxel'), target_input('MatDec','matdec'),
                target_input('Meta','voxel_meta_history')], vertex='chroma:post/voxel_phase'),
            render_pass('copy','voxel_meta_history',[target_input('In','voxel_meta')]),
        ]
    for name,width,height in (('shadow_map',2048,1024),('shadow_map_history',2048,1024),
                              ('shadow_meta',1024,1),('shadow_meta_history',1024,1)):
        chain['targets'][name]=dict(width=width,height=height,persistent=True)
    shadow_inputs=[target_input('MatDec','matdec'),
        target_input('PreviousShadow','shadow_map_history'),
        target_input('CurrentShadowMeta','shadow_meta'),
        target_input('PreviousShadowMeta','shadow_meta_history'),
        target_input('VoxelMeta','matdec' if volume else 'voxel_meta'), *voxel_inputs]
    at=chain['passes'].index(shade)
    chain['passes'][at:at]=[
        render_pass('shadow_meta','shadow_meta',[target_input('MatDec','matdec')]),
        render_pass('shadow_map','shadow_map',shadow_inputs)]
    if not volume:
        chain['targets']['shadow_surface'] = dict(width=2048, height=1024, persistent=True)
        at = chain['passes'].index(shade)
        chain['passes'].insert(at, render_pass('shadow_surface', 'shadow_surface', [
            target_input('Shadow', 'shadow_map'), target_input('MatDec', 'matdec'),
            target_input('CurrentShadowMeta', 'shadow_meta'),
            target_input('PreviousShadowMeta', 'shadow_meta_history'),
            target_input('VoxelMeta', 'voxel_meta'), *voxel_inputs[:2]]))
        shade['inputs'].append(target_input('Surface', 'shadow_surface'))
    shade['inputs'].append(target_input('Shadow','shadow_map'))
    shade['inputs'].extend(voxel_inputs[:1] if volume else voxel_inputs[:2])
    if not volume:
        # Keep the same sampler order as the packaged Dynamic graph.
        shade['inputs'].sort(key=lambda binding: binding['sampler_name'] == 'LightBounds')
    chain['passes'][-1:-1]=[
        render_pass('copy','shadow_map_history',[target_input('In','shadow_map')]),
        render_pass('copy','shadow_meta_history',[target_input('In','shadow_meta')])]
    if not volume:
        chain['targets']['vacancy_depth'] = dict(width=256, height=256)
    return chain


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--static-volume', type=Path, help='Exporter output folder with metadata.json')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--prepare-dynamic', action='store_true', help='Update the source post chain')
    parser.add_argument('--debug', action='store_true', help='Diagnostic grayscale source visibility')
    args = parser.parse_args()
    if (args.static_volume or args.debug) and not args.output:
        parser.error(f'Experimental builds require --output; the release is {DEFAULT_OUTPUT.name}')
    volume = json.loads((args.static_volume/'metadata.json').read_text()) if args.static_volume else None
    source_chain = json.loads((ROOT/CHAIN).read_text())
    chain = configure(source_chain, volume) if volume or args.prepare_dynamic else source_chain
    if args.prepare_dynamic:
        if volume: parser.error('--prepare-dynamic cannot be used with a static volume')
        (ROOT/CHAIN).write_text(json.dumps(chain, indent=2)+'\n', encoding='utf-8')
    replacements = {CHAIN: (json.dumps(chain,indent=2)+'\n').encode()}
    kind = 'Static' if volume else 'Dynamic'
    meta = json.loads((ROOT/'pack.mcmeta').read_text(encoding='utf-8'))
    meta['pack']['description'] += (' Static' if volume else '') + (' Debug' if args.debug else '')
    replacements['pack.mcmeta'] = (json.dumps(meta, ensure_ascii=False, indent=2)+'\n').encode()
    config = (ROOT/CONFIG).read_text()
    if args.debug:
        config = config.replace('#define CHROMA_SHADOW_DEBUG 0', '#define CHROMA_SHADOW_DEBUG 1')
    if volume:
        origin = [round(n * volume['cellsPerBlock']) for n in volume['origin']]
        config = config.replace('#define CHROMA_STATIC_WORLD 0',
            '#define CHROMA_STATIC_WORLD 1\n#define CHROMA_VOX_DIMS ivec3('+','.join(map(str,volume['dims']))+
            ')\n#define CHROMA_VOX_ORIGIN ivec3('+','.join(map(str,origin))+')')
        replacements[CONFIG] = config.encode()
        for name in ('volume','volume_lod1','volume_lod2'):
            replacements[f'assets/chroma/textures/effect/shadows/{name}.png'] = (args.static_volume/(name+'.png')).read_bytes()
        replacements['docs/shadow-world.json'] = (args.static_volume/'metadata.json').read_bytes()
    replacements[CONFIG] = config.encode()
    out = args.output or DEFAULT_OUTPUT
    out.parent.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as archive:
        for path in pack_files():
            relative = path.relative_to(ROOT).as_posix()
            archive.writestr(relative, replacements.pop(relative, path.read_bytes()))
        for relative,data in replacements.items(): archive.writestr(relative,data)
    sha = hashlib.sha256(out.read_bytes()).hexdigest()
    out.with_suffix('.zip.sha256').write_text(f'{sha}  {out.name}\n')
    print(json.dumps(dict(zip=str(out),sha256=sha,mode=kind,bytes=out.stat().st_size)))


if __name__ == '__main__': main()
