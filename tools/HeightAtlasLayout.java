import com.google.gson.GsonBuilder;
import com.google.gson.JsonObject;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.TreeMap;
import net.minecraft.SharedConstants;
import net.minecraft.client.core.registries.BuiltInClientRegistries;
import net.minecraft.client.renderer.texture.SpriteContents;
import net.minecraft.client.renderer.texture.Stitcher;
import net.minecraft.client.renderer.texture.atlas.SpriteResourceLoader;
import net.minecraft.client.renderer.texture.atlas.SpriteSourceList;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.Identifier;
import net.minecraft.server.Bootstrap;
import net.minecraft.server.packs.FilePackResources;
import net.minecraft.server.packs.PackLocationInfo;
import net.minecraft.server.packs.PackResources;
import net.minecraft.server.packs.PackSelectionConfig;
import net.minecraft.server.packs.PackType;
import net.minecraft.server.packs.PathPackResources;
import net.minecraft.server.packs.repository.Pack;
import net.minecraft.server.packs.repository.PackCompatibility;
import net.minecraft.server.packs.repository.PackSource;
import net.minecraft.server.packs.resources.MultiPackResourceManager;
import net.minecraft.util.Mth;
import net.minecraft.world.flag.FeatureFlags;

/** Reads native 26.4.1 block-atlas positions without creating a window or GPU device. */
public final class HeightAtlasLayout {
    private static final Identifier BLOCKS = Identifier.withDefaultNamespace("blocks");

    private static List<PackResources> openStack(Path vanilla, List<Path> paths) {
        var packs = new ArrayList<PackResources>();
        try {
            var vanillaLocation = new PackLocationInfo("vanilla", Component.literal("Vanilla"),
                                                       PackSource.BUILT_IN, Optional.empty());
            // The client JAR contains the built-in assets and no root pack.mcmeta.
            var vanillaMetadata = new Pack.Metadata(Component.empty(), PackCompatibility.COMPATIBLE,
                                                    FeatureFlags.DEFAULT_FLAGS, List.of());
            new FilePackResources.FileResourcesSupplier(vanilla)
                .openResources(vanillaLocation, vanillaMetadata).forEach(packs::add);

            var selection = new PackSelectionConfig(false, Pack.Position.TOP, false);
            for (int i = 0; i < paths.size(); i++) {
                Path path = paths.get(i);
                String name = path.getFileName().toString();
                var location = new PackLocationInfo("file/" + i + "/" + name, Component.literal(name),
                                                    PackSource.DEFAULT, Optional.empty());
                Pack.ResourcesSupplier supplier = Files.isDirectory(path)
                    ? new PathPackResources.PathResourcesSupplier(path)
                    : new FilePackResources.FileResourcesSupplier(path);
                var pack = Pack.readMetaAndCreate(location, supplier, PackType.CLIENT_RESOURCES, selection);
                if (pack == null) {
                    throw new IllegalArgumentException("Could not read resource pack metadata: " + path);
                }
                pack.open().forEach(packs::add);
            }
        } catch (RuntimeException | Error failure) {
            packs.forEach(PackResources::close);
            throw failure;
        }
        return packs;
    }

    private static int effectiveMip(List<SpriteContents> sprites, int requestedMip) {
        // SpriteLoader.stitch lowers the entire atlas to the least aligned
        // sprite frame dimension. The stitcher then uses that mip for padding.
        int smallestSide = Integer.MAX_VALUE;
        int smallestAlignment = 1 << requestedMip;
        for (var sprite : sprites) {
            smallestSide = Math.min(smallestSide, Math.min(sprite.width(), sprite.height()));
            int alignment = Math.min(Integer.lowestOneBit(sprite.width()),
                                     Integer.lowestOneBit(sprite.height()));
            smallestAlignment = Math.min(smallestAlignment, alignment);
        }
        return Mth.log2(Math.min(smallestSide, smallestAlignment));
    }

    private static JsonObject describe(MultiPackResourceManager resources, int requestedMip,
                                       int maxTextureSize, int anisotropyBit) {
        var sprites = new ArrayList<SpriteContents>();
        try {
            // Vanilla's source list accounts for the actual atlas definitions,
            // pack priority and filters. The native loader resolves sprite frames.
            var loader = SpriteResourceLoader.create(Set.of());
            for (var source : SpriteSourceList.load(resources, BLOCKS).list(resources)) {
                SpriteContents sprite = source.get(loader);
                if (sprite != null) {
                    sprites.add(sprite);
                }
            }
            int mip = effectiveMip(sprites, requestedMip);
            var stitcher = new Stitcher<SpriteContents>(maxTextureSize, maxTextureSize, mip, anisotropyBit);
            sprites.forEach(stitcher::registerSprite);
            stitcher.stitch();

            var root = new JsonObject();
            root.addProperty("width", stitcher.getWidth());
            root.addProperty("height", stitcher.getHeight());
            root.addProperty("requested_mip", requestedMip);
            root.addProperty("effective_mip", mip);
            root.addProperty("anisotropy_bit", anisotropyBit);
            var sorted = new TreeMap<String, JsonObject>();
            stitcher.gatherSprites((sprite, x, y, padding) -> {
                var entry = new JsonObject();
                // Atlas UVs start at the image content beyond the stitcher's gutter.
                entry.addProperty("x", x + padding);
                entry.addProperty("y", y + padding);
                entry.addProperty("width", sprite.width());
                entry.addProperty("height", sprite.height());
                sorted.put(sprite.name().toString(), entry);
            });
            var entries = new JsonObject();
            sorted.forEach(entries::add);
            root.add("sprites", entries);
            return root;
        } finally {
            sprites.forEach(SpriteContents::close);
        }
    }

    public static void main(String[] args) throws IOException {
        if (args.length < 5) {
            throw new IllegalArgumentException("Expected client JAR, mip level, max atlas size, anisotropy bit, output, and optional packs");
        }
        SharedConstants.tryDetectVersion();
        Bootstrap.bootStrap();
        BuiltInClientRegistries.bootStrap();
        int mip = Integer.parseInt(args[1]);
        int maxTextureSize = Integer.parseInt(args[2]);
        int anisotropyBit = Integer.parseInt(args[3]);
        var paths = new ArrayList<Path>();
        for (int i = 5; i < args.length; i++) {
            paths.add(Path.of(args[i]));
        }

        try (var resources = new MultiPackResourceManager(PackType.CLIENT_RESOURCES,
                                                           openStack(Path.of(args[0]), paths))) {
            var atlas = describe(resources, mip, maxTextureSize, anisotropyBit);
            var gson = new GsonBuilder().setPrettyPrinting().create();
            Files.writeString(Path.of(args[4]), gson.toJson(atlas) + "\n");
        }
    }
}
