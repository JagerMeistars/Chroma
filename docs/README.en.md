# Chroma — player guide

Dynamic coloured lights and shadows for **Minecraft Java 26.4.1 with Vulkan**. No mod is required. [Русский](README.ru.md).

## Install

1. [Download Chroma-26.4.1.zip](https://github.com/JagerMeistars/Chroma/releases/download/26.4.1/Chroma-26.4.1.zip) or build it from source.
2. Put the ZIP in `minecraft/resourcepacks`, then enable **only one Chroma pack** at highest priority in **Options → Resource Packs**. Every player who wants to see the effect must enable it.
3. Select **Prefer Vulkan** under **Graphics API**, then enable **Improved Transparency**. After replacing the pack, press **F3+T**.

The pack includes an adapter for Sodium 0.9.4. Use mipmap level 4 with anisotropic filtering disabled for the built-in height maps. Restart the client after changing the graphics API. The pack supports the vanilla atlas and the Axiom 6.2.1 layout.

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
| `CHROMA_LITE_TAPS` | `16` samples for soft edges. The supported range is 1 to 16 |
| `CHROMA_LITE_RADIUS` | `0.35` blocks. Raising the radius widens the penumbra |
| `CHROMA_LITE_SOFTNESS` | `1.0` for full softness. A value of `0.0` keeps only the centre sample |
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

For a lighter filter try `CHROMA_LITE_TAPS 8`. Check the edges in motion. Fewer samples can make visible steps.

## Model shadows

Up to 128 lights can move at once. Opaque mobs, items and decoration cast shadows using geometry visible in the current frame. Hidden and off-screen parts can leave an incomplete silhouette. Nearby surfaces cast weaker shadows on models to prevent dark patches. Block height maps do not affect skins.

Block debris, smoke and other regular particles are excluded. Items flying towards the player during pickup use the standard model renderer and retain their shadows. Chroma hides the circular ground shadows beneath mobs, players and items. Disabling the pack restores the behaviour set by the Entity Shadows option.

## Height maps

Separate `*_h.png` sprites in the block atlas control relief under Chroma lamps. Blocks and models use their original textures for color and coverage. Geometry determines silhouettes and shadows. Relief applies to opaque and cutout faces.

Lamp color and falloff also affect first-person hands and items. Their lighting uses an approximate view-space position. In third person, opaque skin pixels are lit using the model's depth. Partially transparent surfaces retain native blending.

1. Create a resource pack with `assets/minecraft/textures/block/stone_h.png` for vanilla stone. Use a grayscale PNG at the same size as the color texture. White raises the surface and black lowers it. For animated textures, paint relief across the entire sprite sheet.
2. Run the generator from the extracted Chroma folder. It uses Python with Pillow, Minecraft 26.4.1 installed in Prism Launcher, and the official Minecraft version JSON. List your active packs using `--pack` from lowest to highest priority, including Chroma and the height map pack.

```shell
python -m pip install Pillow
python tools/height_atlas.py --client-jar minecraft-26.4.1-client.jar --client-metadata minecraft-26.4.1.json --pack Chroma-26.4.1.zip --pack MyHeights.zip --mip 4 --output MyHeights-Lookup.zip
```

3. Enable `MyHeights-Lookup.zip` above the listed packs and keep the source `*_h.png` pack enabled. The generated ZIP contains sprite coordinates in the shared atlas and animation metadata when a height map follows an animated texture.

Match the game's mipmap setting with `--mip`. With anisotropic filtering enabled, pass `maxAnisotropyBit` from `options.txt` with `--anisotropy-bit`. Use 0 for other filters. Rebuild the table and reload resources after changing the selected packs, filtering settings, or texture dimensions. Pass `--prism` if Prism Launcher is installed in another directory.

The shader estimates slope from neighboring height texels. Surfaces without `*_h.png` use their geometric normals. Adjust relief with `CHROMA_NORMAL_STRENGTH` or switch it off with `CHROMA_NORMAL_MAPS 0`.

### Bundled vanilla set

`Chroma-26.4.1.zip` includes 1,236 block height maps and a lookup for two atlas layouts. Recheck relief after adding other sprites or changing the filtering settings.

The generator estimates height from local changes in texture brightness. It keeps cutouts and animation frames and skips empty, uniform and partially transparent sprites. Run the command below in the [source project](BUILD-26.4.1.md) root to build the ZIP in `dist`.

```shell
python -m pip install numpy Pillow
python tools/build.py --vanilla-heights --client-jar minecraft-26.4.1-client.jar --client-metadata minecraft-26.4.1.json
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
