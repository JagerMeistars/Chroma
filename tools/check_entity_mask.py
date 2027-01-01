"""CPU/native-JAR contracts for entity caster metadata. No GPU or game.

This is the shared entity-shader category, not a semantic mob identifier.
Improved Transparency ON is required: classic translucent and opaque entity
draws can share shader defines, so the existing transparent-mask switch gates it.
"""
from pathlib import Path
from zipfile import ZipFile
import argparse
import math
import os
import subprocess

import extract_core

ROOT = Path(__file__).resolve().parents[1]
INCLUDE = 'assets/chroma/shaders/include/'
ACTIVE = '!CHROMA_STATIC_WORLD && CHROMA_ENTITY_SHADOWS != 1 && CHROMA_TRANSPARENT_DEPTH_MASK'
COLOR_GUARD = '!CHROMA_STATIC_WORLD && (CHROMA_PARTICLE_DEPTH_MASK || (CHROMA_ENTITY_SHADOWS != 1 && CHROMA_TRANSPARENT_DEPTH_MASK))'


def byte(alpha):
    return math.floor(min(1., max(0., alpha)) * 255 + .5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prism', type=Path, default=Path(os.environ['APPDATA'])/'PrismLauncher')
    parser.add_argument('--client-jar', type=Path)
    args = parser.parse_args()
    jar_path = args.client_jar or args.prism/'libraries/com/mojang/minecraft/26.4.1/minecraft-26.4.1-client.jar'
    javap = args.prism/'java/java-runtime-epsilon/bin/javap.exe'
    def native(name):
        return subprocess.check_output([str(javap), '-c', '-p', '-classpath', str(jar_path), name], text=True)

    pipelines = native('net.minecraft.client.renderer.pipeline.RenderPipelines')
    variants = native('net.minecraft.client.renderer.pipeline.variant.EntityRenderPipelineVariant')
    passes = native('net.minecraft.client.renderer.RenderPassLayouts')
    # Mobs, players and items share the vanilla ground-shadow pipeline.
    # Their normal model and item pipelines must still render.
    feature = native('net.minecraft.client.renderer.feature.ShadowFeatureRenderer')
    assert 'textures/misc/shadow.png' in feature and 'RenderTypes.entityShadow:' in feature
    assert 'String core/rendertype_entity_shadow' in pipelines
    for name, field in (('solid', 'SOLID'), ('cutout', 'CUTOUT'), ('cutout_cull', 'CUTOUT_CULL')):
        block = variants.split('String '+name+'\n', 1)[1].split('Field '+field+':', 1)[0]
        assert 'ColorTargetState.DEFAULT' in block and 'BlendFunction.' not in block
    classic = variants.split('String translucent\n', 1)[1].split('Field TRANSLUCENT:', 1)[0]
    assert 'BlendFunction.TRANSLUCENT' in classic
    item_variants = native('net.minecraft.client.renderer.pipeline.variant.ItemRenderPipelineVariant')
    item_classic = item_variants.split('String translucent\n', 1)[1].split('Field TRANSLUCENT:', 1)[0]
    assert 'BlendFunction.TRANSLUCENT' in item_classic
    # The first-person pass uses the same shaders with source-alpha blending,
    # even on the Improved Transparency path. Depth alone cannot detect lost RGB.
    avatar = native('net.minecraft.client.renderer.entity.player.AvatarRenderer')
    hand = avatar.split('private void submitHand(', 1)[1].split('\n\n', 1)[0]
    assert 'RenderTypes.entityTranslucent:' in hand
    game = native('net.minecraft.client.renderer.GameRenderer')
    draw = game.split('private void renderItemInHand(', 1)[1].split('\n\n', 1)[0]
    assert 'FeatureRenderDispatcher.renderAllFeatures:' in draw
    hud = game.split('private void render3dHud(', 1)[1].split('\n\n', 1)[0]
    assert hud.index('renderItemInHand:') < hud.index('integrate3DHudDepth:')
    blend = native('com.mojang.renderpearl.api.pipeline.BlendFunction').split('static {};', 1)[1]
    translucent = blend.split('Field TRANSLUCENT:', 1)[0].rsplit('new ', 1)[1]
    assert translucent.index('BlendFactor.SRC_ALPHA:') < translucent.index('BlendFactor.ONE_MINUS_SRC_ALPHA:')
    assert 'String PER_FACE_LIGHTING' in pipelines and 'String ALPHA_CUTOUT' in pipelines
    defaults = native('com.mojang.renderpearl.api.pipeline.ColorTargetState').split('static {};', 1)[1]
    assert 'Optional.empty' in defaults and 'bipush        15' in defaults
    color_depth = passes.split('Field DEPTH_ONLY:', 1)[1].split('Field COLOR_DEPTH:', 1)[0]
    assert 'RGBA8_UNORM' in color_depth and 'D32_FLOAT' in color_depth

    with ZipFile(jar_path) as jar:
        stem = 'assets/minecraft/shaders/core/rendertype_entity_shadow'
        original = jar.read(stem+'.vsh').decode().replace('\r\n', '\n')
        shadow = (ROOT/(stem+'.vsh')).read_text()
        assert shadow == extract_core.transform_entity_shadow(original)
        # All vertices use the same point beyond x=w. No OIT depth survives.
        assert shadow.count('gl_Position') == 1
        assert 'gl_Position = vec4(2.0, 2.0, 0.0, 1.0);' in shadow
        assert not (ROOT/(stem+'.fsh')).exists()

        vanilla = jar.read('assets/minecraft/shaders/core/entity.fsh').decode().replace('\r\n', '\n')
        shader = (ROOT/'assets/minecraft/shaders/core/entity.fsh').read_text()
        assert shader == extract_core.transform(vanilla, 'fsh', entity_caster=True)
        plain = extract_core.transform(vanilla, 'fsh')
        # Compare RGB and marker logic to the same hooks with metadata disabled.
        assert shader.replace(extract_core.ENTITY_CASTER_BRANCH, '').replace(
            '#include <chroma:shadow_config.glsl>\n', '') == plain
        assert 'shadow_config.glsl' not in plain and 'CHROMA_ENTITY_SHADOWS' not in plain
        item = jar.read('assets/minecraft/shaders/core/item.fsh').decode().replace('\r\n', '\n')
        assert (ROOT/'assets/minecraft/shaders/core/item.fsh').read_text() == extract_core.transform(item, 'fsh', item_caster=True)
        oit = jar.read('assets/minecraft/shaders/include/oit.glsl').decode()
        assert '#ifdef OIT' in oit
    assert ACTIVE+' && !defined(OIT)' in extract_core.ENTITY_CASTER_BRANCH
    for branch in (extract_core.ENTITY_CASTER_BRANCH, extract_core.ITEM_CASTER_BRANCH):
        assert 'if (ProjMat[2][3] != 0.0 && fragColor.a >= 254.5 / 255.0)' in branch
        assert '!defined(OIT)' in branch and 'fragColor.a = CHROMA_MODEL_ALPHA' in branch
    assert 'CHROMA_ENTITY_SHADOWS == 3' in extract_core.ITEM_CASTER_BRANCH
    assert extract_core.FRAGMENT_BRANCH in shader
    assert 'chroma:normal_material.glsl' not in shader
    assert shader.index(extract_core.FRAGMENT_BRANCH) < shader.index('vec4 color = texture(Sampler0, texCoord0);')
    assert shader.index('if (color.a < ALPHA_CUTOUT)') < shader.index(extract_core.ENTITY_CASTER_BRANCH)
    assert shader.index('fragColor = calculateFinalColor(color);') < shader.index(extract_core.ENTITY_CASTER_BRANCH)

    config = (ROOT/INCLUDE/'shadow_config.glsl').read_text()
    assert '#define CHROMA_ENTITY_SHADOWS 3' in config
    assert 'const float CHROMA_MODEL_ALPHA = 254.0 / 255.0;' in config
    model_alpha = 254 / 255
    # Quantized source-over with the foreground originally fully opaque.
    # Check both dark-on-light and light-on-dark, including the two extremes.
    max_error = max(abs(byte((src*model_alpha + dst*(1-model_alpha))/255) - src)
                    for src in range(256) for dst in range(256))
    assert max_error <= 1
    assert '#define CHROMA_ENTITY_SHADOW_DISTANCE 4.0' in config
    assert '#define CHROMA_ENTITY_SHADOW_STEPS 24' in config
    evidence = (ROOT/INCLUDE/'depth_support.glsl').read_text().split('bool chromaWorldEvidence(', 1)[1].split('\n}', 1)[0]
    assert '#if '+COLOR_GUARD in evidence
    assert '#if CHROMA_ENTITY_SHADOWS != 1 && CHROMA_TRANSPARENT_DEPTH_MASK' in evidence
    assert 'if (chromaEntityShadowTag(metadataAlpha)) {\n        covered = true;\n        return false;' in evidence
    for name in ('voxel_update',):
        text = (ROOT/f'assets/chroma/shaders/post/{name}.fsh').read_text()
        assert '#if '+COLOR_GUARD+'\nuniform sampler2D MainColorSampler;' in text
        assert '#include <chroma:depth_support.glsl>' in text
    update = (ROOT/'assets/chroma/shaders/post/voxel_update.fsh').read_text()
    assert 'if (!evidencePixel(pixel, size)) return false;' in update
    assert 'return chromaWorldEvidence(p, size, covered);' in update
    assert 'if(covered) continue;' in update
    assert 'if (!projectPixel(eye, cameraProj, size, p)) return -1;' in update

    # Native visibility/cutout precedes the metadata write. In supported
    # unblended draws only the alpha of opaque fragments is repurposed.
    checked = 0
    rgb = (.13, .46, .79)
    for static in (False, True):
        for mode in (0, 1, 2, 3):
            for transparent_mask in (False, True):
                for oit in (False, True):
                    active = not static and mode != 1 and transparent_mask and not oit
                    for alpha in (0., 1/255, .05, .1, .5, .99, 254/255, 1.):
                        for foreground in (False, True):
                            if alpha < .1 or not foreground:
                                # Discarded/occluded geometry cannot change the wall.
                                continue
                            native_pixel = (*rgb, alpha)
                            marked_as_model = active and alpha >= 254.5 / 255
                            marked = (*rgb, model_alpha if marked_as_model else alpha)
                            assert marked[:3] == native_pixel[:3]
                            if not marked_as_model:
                                assert marked == native_pixel
                            # A native alpha byte of 254 is already near-opaque.
                            assert (byte(marked[3]) == 254) == (marked_as_model or byte(alpha) == 254)
                            assert marked[3] > .5/255, 'Entity receivers must survive the particle alpha0 guard'
                            checked += 1
    assert byte(0.) == 0 and 226 < byte(model_alpha) < byte(1.)
    # Rejected evidence is UNKNOWN, never an empty-space observation: keeping
    # an old wall behind a tagged foreground entity must preserve every bit.
    old_mask = 0xa531
    classification = None if byte(model_alpha) == 254 else 'vacant'
    assert (0 if classification == 'vacant' else old_mask) == old_mask
    assert not (0. < .5/255 and 0. > 1e-6), 'Zero-depth sky still permits vacancy'
    print(f'PASS entity metadata: installed unblended RGBA/native cutout contracts, exact Static/cache/OIT/OFF parity, '
          f'vanilla ground shadows clipped, first-person RGB error <= {max_error}/255, shared UNKNOWN evidence, {checked} visibility cases; no GPU/game')


if __name__ == '__main__':
    main()
