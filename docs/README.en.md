# Chroma — player guide

Coloured lights and world shadows for **Minecraft Java 26.4 with Vulkan**. No mod is required. [Русский](README.ru.md).

## Install

1. Get `Chroma-26.4.zip` from the build output or the matching release.
2. Put the ZIP in `minecraft/resourcepacks`, then enable **only one Chroma pack** at highest priority in **Options → Resource Packs**. Every player who wants to see the effect must enable it.
3. Select **Prefer Vulkan** under **Graphics API**, then enable **Improved Transparency**. After replacing the pack, press **F3+T**.

The pack includes a terrain adapter for Sodium 0.9.4 on Minecraft 26.4.

## Spawn your first lamp

You need Creative mode and cheats or operator permission. On a dedicated server, enable `enable-command-block=true`. This long summon belongs in a command block:

```mcfunction
/give @s minecraft:command_block
```

Place the block, paste the summon below **without its leading `/`**, and activate it once with a button. `~ ~2 ~` means two blocks above the command block. The other commands in this guide can be entered in chat.

```mcfunction
/summon minecraft:item_display ~ ~2 ~ {Tags:["chroma.demo","chroma.demo.warm"],Rotation:[0f,0f],billboard:"fixed",item_display:"none",view_range:4f,width:0f,height:0f,item:{id:"minecraft:paper",count:1,components:{"minecraft:item_model":"chroma:marker","minecraft:custom_model_data":{colors:[0xFFBC4D]}}},transformation:{translation:[0f,0f,0f],left_rotation:[0f,0f,0f,1f],scale:[8f,0.3f,1f],right_rotation:[0f,0f,0f,1f]}}
```

This creates a warm light source with a visible halo: colour `0xFFBC4D`, radius **8 blocks**, brightness **0.3**. Place it above a floor or beside a wall to see the light. A decorative lamp model is optional.

## Five light types

Set `minecraft:item_model` to one of these IDs. Reuse any model for multiple lamps; no slot numbers are needed.

| Model ID | Shape |
| --- | --- |
| `chroma:marker` | Light in every direction |
| `chroma:marker_spot_narrow` | Narrow spotlight |
| `chroma:marker_spot` | Medium spotlight |
| `chroma:marker_spot_wide` | Wide spotlight |
| `chroma:marker_dome` | Downward hemisphere; gently flickers |

## Edit or remove a lamp

Each command below affects **only the nearest example lamp within 16 blocks**. For individual lamps in a scene, give each a unique tag and use that tag in the selector. Keep `billboard:"fixed"`, `item_display:"none"` and Z scale `1f`; radius and brightness must stay positive.

```mcfunction
# Colour: 0xRRGGBB; this example is blue
/data modify entity @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] item.components."minecraft:custom_model_data".colors set value [0x66CCFF]
# Radius in blocks
/data modify entity @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] transformation.scale[0] set value 12f
# Brightness
/data modify entity @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] transformation.scale[1] set value 0.15f
# Change to a medium spotlight
/data modify entity @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] item.components."minecraft:item_model" set value "chroma:marker_spot"
# Aim down: [yaw, pitch]
/data modify entity @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] Rotation set value [0f,90f]
# Move two blocks above your current position
/tp @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1] ~ ~2 ~
# Remove this one lamp
/kill @e[type=minecraft:item_display,tag=chroma.demo.warm,distance=..16,sort=nearest,limit=1]
```

Use `Rotation` to aim a spotlight. The hemisphere always points down.

| Rotation component | Values |
| --- | --- |
| Yaw | `0` south, `90` west, `-90` east, `180` north |
| Pitch | `0` horizontal, `90` down, `-90` up |

## Global settings

All settings are in **`assets/chroma/shaders/include/settings.glsl`**.

Extract the pack into a folder in `resourcepacks`; `pack.mcmeta` and `assets` must be directly inside it. Enable that folder **instead of the ZIP**. Open `settings.glsl` in a text editor, change the value after the setting's name, save, then press **F3+T**.

| Setting | Default and effect |
| --- | --- |
| `CHROMA_SHADOWS_ENABLED` | `1`: shadows on; `0`: off (light passes through walls) |
| `CHROMA_SHADOW_QUALITY` | `2`: normal; `1`: faster, coarser shadows |
| `CHROMA_SOURCE_SIZE` | `0.35`: larger values soften shadow edges |
| `CHROMA_SHADOW_PIXELATE` | `1`: pixelated light and shadows; `0`: smooth |
| `CHROMA_SHADOW_PIXELS_PER_BLOCK` | `16`: higher values make smaller pixels |
| `CHROMA_NORMAL_MAPS` | `1`: texture relief on; `0`: off |
| `CHROMA_NORMAL_STRENGTH` | `1.0`: relief strength; `0.5`: subtler |
| `CHROMA_GLOW_ENABLED` | `1`: lamp halo on; `0`: off |
| `CHROMA_GLOW_RADIUS` | `0.35`: halo radius in blocks |
| `CHROMA_GLOW_STRENGTH` | `0.04`: halo brightness |
| `CHROMA_GLOW_SOFTNESS` | `1.0`: default soft edge; `0.5`: sharper; `2.0`: softer |
| `CHROMA_FLICKER_AMOUNT` | `0.12`: hemisphere flicker; `0.0`: off |
| `CHROMA_FLICKER_SPEED` | `0.9`: higher values make flicker faster |

For more FPS, try `CHROMA_SHADOW_QUALITY 1` or turn shadows off with `CHROMA_SHADOWS_ENABLED 0`.

## Height maps

Separate `*_h.png` sprites in the block atlas control relief under Chroma lamps. Blocks and models use their original textures for color and coverage. Geometry determines silhouettes and shadows. Relief applies to opaque and cutout faces.

Lamp color and falloff also affect first-person hands and items. Their lighting uses an approximate view-space position. In third person, opaque skin pixels are lit using the model's depth. Partially transparent surfaces retain native blending.

1. Create a resource pack with `assets/minecraft/textures/block/stone_h.png` for vanilla stone. Use a grayscale PNG at the same size as the color texture. White raises the surface and black lowers it. For animated textures, paint relief across the entire sprite sheet.
2. Run the generator from the extracted Chroma folder. It uses Python with Pillow, Minecraft 26.4 installed in Prism Launcher, and the official Minecraft version JSON. List your active packs using `--pack` from lowest to highest priority, including Chroma and the height map pack.

```shell
python -m pip install Pillow
python tools/height_atlas.py --client-jar minecraft-26.4-client.jar --client-metadata minecraft-26.4.json --pack Chroma-26.4.zip --pack MyHeights.zip --mip 4 --output MyHeights-Lookup.zip
```

3. Enable `MyHeights-Lookup.zip` above the listed packs and keep the source `*_h.png` pack enabled. The generated ZIP contains sprite coordinates in the shared atlas and animation metadata when a height map follows an animated texture.

Match the game's mipmap setting with `--mip`. With anisotropic filtering enabled, pass `maxAnisotropyBit` from `options.txt` with `--anisotropy-bit`. Use 0 for other filters. Rebuild the table and reload resources after changing the selected packs, filtering settings, or texture dimensions. Pass `--prism` if Prism Launcher is installed in another directory.

The shader estimates slope from neighboring height texels. Surfaces without `*_h.png` use their geometric normals. Adjust relief with `CHROMA_NORMAL_STRENGTH` or switch it off with `CHROMA_NORMAL_MAPS 0`.

### Bundled vanilla set

The `Chroma-26.4.zip` release contains Chroma, 1,236 generated vanilla block height maps, and their shared atlas lookup. Enable this archive on a Vulkan profile with mipmap level 4 and anisotropic filtering off. The lookup is calibrated for a profile with only this resource pack enabled.

The height maps use local brightness changes in the original textures. Generation preserves cutouts and animation frame layouts. Empty, uniform, and partially transparent sprites are skipped. The command below builds the release archive in `dist/release-26.4`.

```shell
python -m pip install numpy Pillow
python tools/build.py --vanilla-heights --client-jar minecraft-26.4-client.jar --client-metadata minecraft-26.4.json
```

## Optional flashlight

Put `Chroma-Flashlight-Test-26.4.zip` in your world's `datapacks` folder, then run as a player:

```mcfunction
/reload
/function chroma_flashlight:start
```

Stop with `/function chroma_flashlight:stop` before removing the datapack. It creates **one active flashlight**: a white medium spotlight, radius 16, brightness 0.3, following the owner's eyes and direction. Starting replaces the previous owner. It counts toward the light limit; fast turns may show slight following lag.

## Practical limits

- Up to **128 simultaneously rendered lamps**. Sources must be loaded and rendered; many overlapping lights can reduce FPS.
- Objects you have not looked at may cast incorrect shadows. Look at an area after moving or changing blocks there. Press **F3+T** after changing worlds or dimensions.
- The halo may be hidden when glass, water or an in-world interface covers the lamp centre.
- Chroma uses the surface's existing colour and texture; its brightness also depends on vanilla lighting.
- Everything is **visual**: block-light levels and mob spawning do not change.
