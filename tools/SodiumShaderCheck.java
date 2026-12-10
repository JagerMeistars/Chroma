import java.io.IOException;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.zip.ZipFile;
import net.caffeinemc.mods.sodium.client.render.chunk.shader.ShaderCompilationParameters;
import net.caffeinemc.mods.sodium.client.render.chunk.shader.SodiumTerrainPipelines;
import net.caffeinemc.mods.sodium.client.render.chunk.terrain.DefaultTerrainRenderPasses;
import net.caffeinemc.mods.sodium.client.render.chunk.vertex.format.impl.CompactChunkVertex;
import net.minecraft.SharedConstants;
import net.minecraft.client.renderer.RenderPassLayouts;
import net.minecraft.client.renderer.ShaderDefines;
import net.minecraft.client.renderer.oit.OitStage;

/** Compiles the shaders against the actual 26.4 Sodium pipeline definitions. */
public final class SodiumShaderCheck {
    public static void main(String[] args) throws IOException {
        SharedConstants.tryDetectVersion();
        try (var pack = new ZipFile(args[0]); var vanilla = new ZipFile(args[1]); var sodium = new ZipFile(args[2]);
             var source = new ValidatePack.Resources(pack, sodium, vanilla);
             var compiler = new ValidatePack.VulkanCompiler(Path.of(args[3]))) {
            var vertexFormat = new CompactChunkVertex();
            for (var layer : DefaultTerrainRenderPasses.ALL) {
                var stages = layer.isTranslucent()
                        ? new OitStage[] {null, OitStage.DEPTH_BOUNDS, OitStage.TRANSMITTANCE, OitStage.ACCUMULATE}
                        : new OitStage[] {null};
                for (var stage : stages) {
                    var tested = new HashSet<ShaderDefines>();
                    for (int fog = 0; fog < 3; fog++) {
                        for (boolean waterMask : List.of(false, true)) {
                            for (boolean sphericalFog : List.of(false, true)) {
                                var parameters = new ShaderCompilationParameters(
                                        layer, stage, fog > 0, fog > 1, waterMask, sphericalFog, vertexFormat);
                                var pipeline = SodiumTerrainPipelines.compileProgram(parameters);
                                var subpass = stage == null ? RenderPassLayouts.COLOR_DEPTH.subpass(0) : stage.subpass();
                                if (tested.add(pipeline.getShaderDefines())) {
                                    compiler.check(pipeline, subpass, source);
                                }
                            }
                        }
                    }
                }
            }
            compiler.report("SODIUM");
        }
    }
}
