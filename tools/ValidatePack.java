import com.google.gson.JsonParser;
import com.mojang.blaze3d.pipeline.PipelineBuilder;
import com.mojang.blaze3d.pipeline.RenderPipeline;
import com.mojang.blaze3d.pipeline.ShaderSource;
import com.mojang.renderpearl.api.device.DeviceFeatures;
import com.mojang.renderpearl.api.device.DeviceInfo;
import com.mojang.renderpearl.api.device.DeviceType;
import com.mojang.renderpearl.api.device.GpuDevice;
import com.mojang.renderpearl.api.device.HintsAndWorkarounds;
import com.mojang.renderpearl.api.pipeline.BindGroupLayout;
import com.mojang.renderpearl.api.pipeline.ColorTargetState;
import com.mojang.renderpearl.api.pipeline.CompiledRenderPipeline;
import com.mojang.renderpearl.api.pipeline.PrimitiveTopology;
import com.mojang.renderpearl.api.pipeline.RenderPassLayout;
import com.mojang.renderpearl.api.pipeline.ShaderType;
import com.mojang.renderpearl.api.pipeline.UniformType;
import com.mojang.renderpearl.frontend.shaders.SPIRVModule;
import com.mojang.serialization.JsonOps;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipFile;
import net.minecraft.SharedConstants;
import net.minecraft.client.CloudStatus;
import net.minecraft.client.renderer.PostChain;
import net.minecraft.client.renderer.PostChainConfig;
import net.minecraft.client.renderer.RenderPassLayouts;
import net.minecraft.client.renderer.ShaderManager.PipelineCompilationContext;
import net.minecraft.client.renderer.pipeline.RenderPipelines;
import net.minecraft.client.renderer.state.OptionsRenderState;
import net.minecraft.resources.Identifier;
import net.minecraft.server.packs.PackType;
import net.minecraft.server.packs.metadata.pack.PackFormat;

/** Compiles with Minecraft's Vulkan settings and validates native pipeline bindings. */
public final class ValidatePack {
    static final class Resources implements ShaderSource {
        private final List<ZipFile> layers;
        private final Map<Identifier, CachedIncludeSource> includes = new HashMap<>();

        Resources(ZipFile... layers) {
            this.layers = List.of(layers);
        }

        boolean overrides(Identifier shader, ShaderType type) {
            return layers.getFirst().getEntry(shaderPath(shader, type)) != null;
        }

        String read(String path) {
            for (var layer : layers) {
                var entry = layer.getEntry(path);
                if (entry == null) continue;
                try (var stream = layer.getInputStream(entry)) {
                    return new String(stream.readAllBytes(), StandardCharsets.UTF_8);
                } catch (IOException ex) {
                    throw new UncheckedIOException(ex);
                }
            }
            throw new IllegalArgumentException("Missing resource: " + path);
        }

        private static String shaderPath(Identifier id, ShaderType type) {
            String extension = type == ShaderType.VERTEX ? ".vsh" : ".fsh";
            return "assets/" + id.getNamespace() + "/shaders/" + id.getPath() + extension;
        }

        @Override
        public String getShader(Identifier id, ShaderType type) {
            return read(shaderPath(id, type));
        }

        @Override
        public CachedIncludeSource getInclude(Identifier id) {
            return includes.computeIfAbsent(id, key -> {
                try {
                    String path = "assets/" + key.getNamespace() + "/shaders/include/" + key.getPath();
                    return CachedIncludeSource.create(key, read(path));
                } catch (IllegalArgumentException | UncheckedIOException ex) {
                    return CachedIncludeSource.createError(ex.toString());
                }
            });
        }

        @Override
        public void close() {
            includes.values().forEach(CachedIncludeSource::close);
        }
    }

    static final class VulkanCompiler implements AutoCloseable {
        private static final DeviceInfo VULKAN = new DeviceInfo(
                "Offline Vulkan check", "", "", true, "Vulkan", 1.0f, null,
                new DeviceFeatures(false, false, true, true, true, true, true, true, true),
                Set.of(), new HintsAndWorkarounds(false, false, false, false), DeviceType.OTHER);
        private final Path output;
        private final PipelineBuilder builder;
        private int pipelines;
        private int stages;
        private int failures;

        VulkanCompiler(Path output) throws IOException {
            this.output = Files.createDirectories(output);
            var device = (GpuDevice) Proxy.newProxyInstance(GpuDevice.class.getClassLoader(),
                    new Class<?>[] {GpuDevice.class}, (proxy, method, args) -> switch (method.getName()) {
                        case "getDeviceInfo" -> VULKAN;
                        case "createSpvModule" -> new SPIRVModule((String) args[0], (ByteBuffer) args[1],
                                (ShaderType) args[2], (String) args[3]);
                        case "compilePipeline" -> {
                            save((CompiledRenderPipeline.CreateInfo) args[0]);
                            yield CompiledRenderPipeline.Pending.NULL;
                        }
                        default -> throw new UnsupportedOperationException(method.getName());
                    });
            builder = new PipelineBuilder(device);
        }

        private void save(CompiledRenderPipeline.CreateInfo pipeline) {
            for (var module : pipeline.shaders()) {
                var buffer = module.spv().duplicate();
                var bytes = new byte[buffer.remaining()];
                buffer.get(bytes);
                // SPIR-V byte order is little-endian on the supported desktop clients.
                if (bytes.length < 20 || bytes.length % 4 != 0
                        || bytes[0] != 3 || bytes[1] != 2 || bytes[2] != 35 || bytes[3] != 7) {
                    throw new IllegalStateException("Invalid SPIR-V header: " + module.name());
                }
                String safeName = pipeline.name().replaceAll("[^a-zA-Z0-9_-]", "_");
                String file = "%04d-%s-%s.spv".formatted(pipelines, safeName, module.type().name().toLowerCase(java.util.Locale.ROOT));
                try {
                    Files.write(output.resolve(file), bytes);
                } catch (IOException ex) {
                    throw new UncheckedIOException(ex);
                }
                stages++;
            }
            pipelines++;
        }

        void check(RenderPipeline pipeline, RenderPassLayout.Subpass subpass, Resources source) {
            int before = pipelines;
            // PipelineBuilder owns and closes the SPIR-V modules after the callback.
            builder.compilePipeline(pipeline, subpass, source);
            if (before == pipelines) {
                failures++;
                System.err.println("VULKAN FAILED " + pipeline.getLocation() + " " + pipeline.getShaderDefines());
            }
        }

        void report(String kind) {
            System.out.printf("VULKAN %s pipelines=%d stages=%d failures=%d%n", kind, pipelines, stages, failures);
            if (failures != 0 || pipelines == 0 || stages < 2) {
                throw new IllegalStateException("Vulkan pipeline validation failed");
            }
        }

        @Override
        public void close() {
            builder.close();
        }
    }

    private record PipelineVariant(Identifier location, Map<ShaderType, Identifier> shaders,
                                   net.minecraft.client.renderer.ShaderDefines defines, RenderPassLayout.Subpass subpass) {}

    private static void checkCore(Resources source, VulkanCompiler compiler) {
        var keys = new LinkedHashSet<>(RenderPipelines.staticPipelinesToPrecompile().toList());
        for (boolean fog : List.of(false, true)) {
            for (boolean transparency : List.of(false, true)) {
                for (boolean multidraw : List.of(false, true)) {
                    var options = new OptionsRenderState();
                    options.improvedFog = fog;
                    options.improvedTransparency = transparency;
                    options.cloudStatus = CloudStatus.FANCY;
                    keys.addAll(RenderPipelines.dynamicPipelinesToPrecompile(
                            new PipelineCompilationContext(options, multidraw)).toList());
                    options.cutoutLeaves = true;
                    keys.addAll(RenderPipelines.dynamicPipelinesToPrecompile(
                            new PipelineCompilationContext(options, multidraw)).toList());
                }
            }
        }

        var variants = new HashSet<PipelineVariant>();
        var exercised = new HashSet<Identifier>();
        for (var key : keys) {
            var pipeline = key.pipeline();
            var shaders = pipeline.getShaders();
            if (shaders.entrySet().stream().noneMatch(stage -> source.overrides(stage.getValue(), stage.getKey()))) {
                continue;
            }
            if (variants.add(new PipelineVariant(pipeline.getLocation(), shaders, pipeline.getShaderDefines(), key.subpass()))) {
                compiler.check(pipeline, key.subpass(), source);
                exercised.addAll(shaders.values());
            }
        }
        System.out.println("CORE_VULKAN_VARIANTS " + variants.size() + " SHADERS " + exercised.stream().sorted().toList());
    }

    private static void checkPostChain(String path, Resources source, VulkanCompiler compiler) {
        var json = JsonParser.parseString(source.read(path));
        var chain = PostChainConfig.CODEC.parse(JsonOps.INSTANCE, json).getOrThrow();
        var targets = new HashSet<>(chain.internalTargets().keySet());
        targets.add(PostChain.MAIN_TARGET_ID);
        for (int index = 0; index < chain.passes().size(); index++) {
            var pass = chain.passes().get(index);
            pass.referencedTargets().forEach(target -> {
                if (!targets.contains(target)) throw new IllegalArgumentException(path + " missing target " + target);
            });
            var bindings = BindGroupLayout.builder();
            for (var input : pass.inputs()) {
                bindings.withUniform(input.samplerName() + "Sampler", UniformType.COMBINED_IMAGE_SAMPLER);
            }
            if (!pass.inputs().isEmpty()) bindings.withUniform("SamplerInfo", UniformType.UNIFORM_BUFFER);
            for (String uniform : pass.uniforms().keySet()) {
                bindings.withUniform(uniform, UniformType.UNIFORM_BUFFER);
            }
            String effect = path.substring("assets/".length(), path.length() - ".json".length());
            var pipeline = RenderPipeline.builder(RenderPipelines.GLOBALS_SNIPPET)
                    .withLocation(Identifier.fromNamespaceAndPath("chroma", effect + "/" + index))
                    .withPrimitiveTopology(PrimitiveTopology.TRIANGLES)
                    .withVertexShader(pass.vertexShaderId())
                    .withFragmentShader(pass.fragmentShaderId())
                    .withBindGroupLayout(bindings.build())
                    .withColorTargetState(ColorTargetState.DEFAULT)
                    .build();
            compiler.check(pipeline, RenderPassLayouts.COLOR_ONLY.subpass(0), source);
        }
        System.out.println("POST_CHAIN_VULKAN " + path + " passes=" + chain.passes().size());
    }

    public static void main(String[] args) throws IOException {
        SharedConstants.tryDetectVersion();
        try (var pack = new ZipFile(args[0]); var vanilla = new ZipFile(args[1]);
             var source = new Resources(pack, vanilla); var compiler = new VulkanCompiler(Path.of(args[2]))) {
            var metadata = JsonParser.parseString(source.read("pack.mcmeta")).getAsJsonObject().get("pack");
            var formats = PackFormat.packCodec(PackType.CLIENT_RESOURCES).codec().parse(JsonOps.INSTANCE, metadata).getOrThrow();
            if (!formats.isValueInRange(SharedConstants.getCurrentVersion().packVersion(PackType.CLIENT_RESOURCES))) {
                throw new IllegalArgumentException("Pack is incompatible with the selected client: " + formats);
            }
            System.out.println("PACK_FORMAT " + formats);
            checkCore(source, compiler);
            var effects = pack.stream().map(entry -> entry.getName())
                    .filter(path -> path.contains("/post_effect/") && path.endsWith(".json")).sorted().toList();
            if (effects.isEmpty()) throw new IllegalArgumentException("No pack post effects");
            for (String path : effects) checkPostChain(path, source, compiler);
            compiler.report("VANILLA");
        }
    }
}
