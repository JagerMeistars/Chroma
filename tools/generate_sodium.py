"""Regenerate the Minecraft 26.4 Chroma adapter from Sodium 0.9.4 Fabric shaders."""
from argparse import ArgumentParser
import json
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
SHADER = Path('assets/sodium/shaders/blocks/block_layer_opaque')


def insert_after(source, anchor, text):
    if source.count(anchor) != 1:
        raise ValueError(f'Sodium shader hook changed: {anchor.strip()}')
    return source.replace(anchor, anchor + text)


def transform_vertex(source):
    source = insert_after(source, 'layout(location = 3) out float v_fadeFactor;\n', '''
// Chroma material data uses free locations, leaving 4/5 available to fog extensions.
layout(location = 6) out vec3 chromaMaterialEye;
layout(location = 7) flat out ivec2 chromaMaterialPhase;
''')
    return insert_after(source, '    vec3 position = (_vert_position + translation) - u_CameraOffset;\n', '''
    chromaMaterialEye = (u_ModelViewMatrix * vec4(position, 1.0)).xyz;
    chromaMaterialPhase = ivec2(round(_vert_tex_diffuse_coord / u_TexelSize)) & ivec2(3);
''')


def transform_fragment(source):
    source = insert_after(source, '#include <minecraft:oit.glsl>\n', '''
#include <chroma:normal_material.glsl>
layout(location = 6) in vec3 chromaMaterialEye;
layout(location = 7) flat in ivec2 chromaMaterialPhase;
''')
    source = insert_after(source, '''    vec4 color = u_UseRGSS ? sampleRGSS(u_BlockTex, v_TexCoord, u_TexelSize) : sampleNearest(u_BlockTex, v_TexCoord, u_TexelSize);
''', '''    ivec2 phase = textureSize(u_BlockTex, 2).x > 0 ? ivec2(0) : chromaMaterialPhase;
    ChromaMaterial material = chromaSampleTerrainMaterial(u_BlockTex, v_TexCoord,
        color, phase, u_UseRGSS);
    color = material.color;
''')
    return insert_after(source, '    fragColor = calculateFinalColor(color);\n', '''
    #if !defined(OIT_ACCUMULATE)
    // Blended layers use 0.01; normal metadata is only written by opaque or cutout layers.
    #ifdef ALPHA_CUTOUT
    if (ALPHA_CUTOUT >= 0.5)
    #endif
    if (u_ProjectionMatrix[2][3] != 0.0)
        fragColor.a = material.mapped ? chromaMaterialAlpha(material, chromaMaterialEye,
            v_TexCoord, transpose(mat3(u_ModelViewMatrix))) : 1.0;
    #endif
''')


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--sodium-jar', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=ROOT)
    args = parser.parse_args()
    with ZipFile(args.sodium_jar) as archive:
        metadata = json.loads(archive.read('fabric.mod.json'))
        if metadata['version'] != '0.9.4+mc26.4':
            raise ValueError(f'Expected Sodium 0.9.4+mc26.4, got {metadata["version"]}')
        for suffix, transform in (('.vsh', transform_vertex), ('.fsh', transform_fragment)):
            path = SHADER.with_suffix(suffix)
            source = archive.read(path.as_posix()).decode('utf-8').replace('\r\n', '\n')
            destination = args.output / path
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_text(transform(source), encoding='utf-8', newline='\n')


if __name__ == '__main__':
    main()
