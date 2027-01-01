"""CPU contract checks for the current-frame model pass in Chroma 26.4.1.

No GPU or Minecraft process is required. Run with assertions enabled.
"""
import json
import math
from pathlib import Path
from random import Random
import struct

ROOT = Path(__file__).resolve().parents[1] / "assets"
SHADERS = ROOT / "chroma/shaders"
LIVE = 0x40000000


def source(name):
    return "".join((SHADERS / name).read_text(encoding="utf-8").split())


def check_graph():
    graph = json.loads((ROOT / "minecraft/post_effect/end_of_frame.json").read_bytes())
    passes = graph["passes"]
    by_name = {p["fragment_shader"].split("/")[-1]: p for p in passes}
    stages = ["clear_depth", "actor_rows", "actor_merge", "penumbra"]
    order = [passes.index(by_name[name]) for name in stages]
    assert order == sorted(order)
    assert passes.index(by_name["shadow_map"]) < order[2]
    for name, out, inputs in [
        ("clear_depth", "clear_depth", {"InDepth": "minecraft:main", "MainColor": "minecraft:main"}),
        ("actor_rows", "actor_rows", {"Clearance": "clear_depth"}),
        ("shadow_map", "shadow_world", {"Voxel": "voxel", "Jobs": "shadow_jobs"}),
        ("actor_merge", "shadow_map", {"World": "shadow_world", "Rows": "actor_rows",
                                       "InDepth": "minecraft:main", "MainColor": "minecraft:main",
                                       "Clearance": "clear_depth"}),
        ("penumbra", "penumbra", {"World": "shadow_world", "Shadow": "shadow_map"}),
    ]:
        stage = by_name[name]
        bindings = {v["sampler_name"]: v.get("target") for v in stage["inputs"]}
        assert stage["output"] == out and inputs.items() <= bindings.items()
        assert out not in bindings.values()
        if "InDepth" in bindings:
            depth = next(v for v in stage["inputs"] if v["sampler_name"] == "InDepth")
            assert depth.get("use_depth_buffer") is True
    for k, width, height in (("actor_rows", 2, 512), ("clear_depth", 512, 512),
                             ("shadow_world", 1056, 528), ("shadow_map", 1056, 528),
                             ("penumbra", 1056, 528)):
        t = graph["targets"][k]
        assert (t["width"], t["height"]) == (width, height)
    assert "#defineCHROMA_ENTITY_SHADOWS3" in source("include/shadow_config.glsl")
    assert "CHROMA_CLEAR_TILE=8;" in source("include/clear_depth.glsl")
    clear = source("post/clear_depth.fsh")
    assert "packHalf2x16(actorZ)|0x40000000u" in clear
    config = source("include/shadow_config.glsl")
    assert "CHROMA_MODEL_ALPHA=254.0/255.0;" in config
    assert "abs(alpha-CHROMA_MODEL_ALPHA)<0.5/255.0" in config
    assert "lessThan(abs(alpha-CHROMA_MODEL_ALPHA),vec4(0.5/255.0))" in config
    assert clear.count("chromaEntityShadowTag(alpha)") == 2 and "0.5/255.0,alpha" in clear
    assert "model=chromaEntityShadowTag(material);" in source("include/evaluate.glsl")
    merge = source("post/actor_merge.fsh")
    assert "fragColor=world;if(viewRange.y<=0.0)return;" in merge
    assert "!chromaEntityShadowTag(tag)" in merge
    assert "vec2(.9985,1.0015),vec2(-.012,.21)" in merge
    assert "vec2(-.005,.18)" in merge
    assert "if(!model)worldReceiver=chromaShadowReceiver" in source("include/evaluate.glsl")
    assert "if(model)visibility=chromaModelShadow" in source("include/evaluate.glsl")
    assert "radial+(live?128.:0.)" in source("post/penumbra.fsh")
    assert "smoothstep(vec4(.32),vec4(1.40),gap)" in source("include/shadow_filter.glsl")


def occupancy(z, alpha):
    # The high marker bit distinguishes model tiles from the scalar world depth.
    z = [value for value, tag in zip(z, alpha) if tag == 254 and 1e-6 < value < .999999]
    if not z:
        return None
    packed = struct.unpack("<I", struct.pack("<ee", max(z), min(z)))[0]
    assert not packed & LIVE
    marked = packed | LIVE
    conservative = struct.unpack("<f", struct.pack("<I", marked))[0]
    assert math.isfinite(conservative) and conservative >= 2.
    return struct.unpack("<ee", struct.pack("<I", marked & (LIVE - 1)))


def check_bounds():
    assert occupancy([.01, .5, .2, .8, 0., 1.], [0, 2, 226, 255, 254, 254]) is None
    assert [k for k in range(256) if occupancy([.125], [k])] == [254]
    rng = Random(2641)
    for _ in range(8192):
        # Standard and finite-far-plane reverse Z. Cover subpixel distances
        # up to the practical 256-block model range.
        near = .05
        bias = rng.choice((0., near / 512., near / 1024.))
        view = [2. ** rng.uniform(-4., 8.) for _ in range(4)]
        depth = [near / distance - bias for distance in view]
        z = occupancy(depth + [.88, .77], [254] * 4 + [0, 2])
        lo = .9985 * near / (z[0] + bias) - .012
        hi = 1.0015 * near / (z[1] + bias) + .21
        # Every exact per-pixel hit must survive the packed tile test.
        assert lo <= min(view) - .005 and max(view) + .18 <= hi
        for inv, scale, margin, expected in ((z[0], .9985, -.012, lo), (z[1], 1.0015, .21, hi)):
            v = (inv + bias) / near
            assert math.isclose(v / (scale + margin * v), 1. / expected, rel_tol=1e-11)
        # Perspective interpolation along a screen-space ray must map back
        # to the same world distance on the segment, even when reversed.
        a, b = view[:2]
        t = rng.random()
        inv = (1. - t) / a + t / b
        u = t / b / inv
        assert 0. <= u <= 1. and math.isclose(a + u * (b - a), 1. / inv, rel_tol=1e-10)


def smoothstep(a, b, x):
    t = min(1., max(0., (x - a) / (b - a)))
    return t * t * (3. - 2. * t)


def coverage(alpha, distance, radius):
    gap = distance - .012 - ((alpha & 127) + .5) * (radius / 127.)
    return smoothstep(.32, 1.4, gap) if alpha & 128 else smoothstep(-.015, .065, gap)


def check_receivers():
    for radius in (2., 4., 8., 9., 12., 16., 24., 32.):
        for step in range(1025):
            hit = radius * step / 1024.
            q = round(hit / radius * 127.)
            assert coverage(128 | q, hit, radius) == 0.
            assert coverage(128 | q, hit + .30, radius) == 0.
            assert coverage(255, hit, radius) == 0.
            if hit + 1.7 <= radius:
                assert coverage(128 | q, hit + 1.7, radius) == 1.
                assert coverage(q, hit + .35, radius) == 1.
    for lights in range(1, 129):
        side, columns = (128, 8) if lights <= 16 else (64, 16)
        assert columns * (side + 2) <= 1056
        assert math.ceil(lights / columns) * (side + 2) <= 528


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O")
    check_graph()
    check_bounds()
    check_receivers()
    print("PASS model pass bindings, alpha tags, 8192 tile bounds, model and wall coverage, 128 lamp slots (CPU)")
