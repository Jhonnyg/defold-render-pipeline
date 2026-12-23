import com.dynamo.bob.util.BobProjectProperties;
import com.dynamo.bob.util.TextureUtil;
import com.dynamo.gamesys.proto.ModelProto.Model;
import com.dynamo.graphics.proto.Graphics.TextureProfiles;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

// Run with the same Bob jar used to build the filtering example.
class TextureProfilesSpec {
    // Both Sponza presets should start in the same rendering mode when used alone.
    static void checkPreset(Path build, String profile) throws Exception {
        var project = new BobProjectProperties();
        try (var input = Files.newInputStream(build.resolve("game.projectc"))) {
            project.load(input);
        }
        if (!"/examples/sponza/sponza.collectionc".equals(project.getStringValue("bootstrap", "main_collection"))
                || !("/drp/features/textures/" + profile).equals(project.getStringValue("graphics", "texture_profiles"))
                || !"0".equals(project.getStringValue("display", "samples"))
                || !"smaa".equals(project.getStringValue("drp", "aa_method"))
                || !"high".equals(project.getStringValue("drp", "aa_quality"))
                || !"4x".equals(project.getStringValue("drp", "texture_filtering")))
            throw new AssertionError(build + " should start Sponza with " + profile + ", SMAA High and 4x filtering");
    }

    static void checkProfile(TextureProfiles profiles, String path, String name, boolean mipmaps) {
        var profile = TextureUtil.getTextureProfileByPath(profiles, path);
        if (profile == null || !profile.getName().equals(name) || profile.getPlatforms(0).getMipmaps() != mipmaps)
            throw new AssertionError(path + " should match " + name);
        if (mipmaps && profile.getPlatforms(0).getPremultiplyAlpha())
            throw new AssertionError(path + " should retain straight alpha");
    }

    static int dataStart(byte[] bytes) {
        return 4 + ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).getInt();
    }

    // Independent UV-space check of quantized mask levels with repeat wrapping.
    static double filteredCoverage(byte[] bytes, int offset, int w, int h) {
        int passing = 0;
        for (int y = 0; y < 4*h; y++) {
            double v = (y % 4 + 0.5) / 4;
            int row = offset + 4*w*(y/4) + 3;
            int next = offset + 4*w*((y/4 + 1) % h) + 3;
            for (int x = 0; x < 4*w; x++) {
                double u = (x % 4 + 0.5) / 4;
                int left = 4*(x/4), right = 4*((x/4 + 1) % w);
                double a = (1-u)*(bytes[row+left] & 255) + u*(bytes[row+right] & 255);
                double b = (1-u)*(bytes[next+left] & 255) + u*(bytes[next+right] & 255);
                if ((1-v)*a + v*b >= 127.5) passing++;
            }
        }
        return (double) passing / (16*w*h);
    }

    static void checkFiltered(Path file, byte[] bytes, Path ordinary, boolean mask) throws Exception {
        var image = TextureUtil.textureResourceBytesToTextureImage(bytes).getAlternatives(0);
        var before = Files.readAllBytes(ordinary);
        int base = dataStart(bytes), original = dataStart(before);
        int size = image.getMipMapSize(0);
        if (!Arrays.equals(bytes, base, base+size, before, original, original+size))
            throw new AssertionError(file + " changed level zero");
        double target = 0, filteredTarget = 0;
        for (int level = 0; level < image.getMipMapSizeCount(); level++) {
            int offset = base + image.getMipMapOffset(level);
            int w = image.getMipMapDimensions(level*2), h = image.getMipMapDimensions(level*2+1);
            if (image.getMipMapSize(level) != w*h*(mask ? 4 : 3))
                throw new AssertionError("Expected uncompressed Sponza textures");
            if (mask) {
                int passing = 0;
                for (int i = 0; i < w*h; i++) if ((bytes[offset+4*i+3] & 255) >= 128) passing++;
                double coverage = (double) passing / (w*h);
                double filtered = filteredCoverage(bytes, offset, w, h);
                if (level == 0) {
                    target = coverage;
                    filteredTarget = filtered;
                }
                if (Math.abs(coverage - target) > Math.max(0.01, 0.5 / (w*h)))
                    throw new AssertionError(file + " coverage " + coverage + " at " + w + "x" + h);
                if (w*h > 1 && Math.abs(filtered - filteredTarget) > 0.01)
                    throw new AssertionError(file + " bilinear coverage " + filtered + " at " + w + "x" + h);
                if (w == 8) System.out.printf("%s %.2f%% at base, %.2f%% at 8x8, bilinear %.2f%% to %.2f%%%n",
                        file.getFileName(), 100*target, 100*coverage, 100*filteredTarget, 100*filtered);
            } else if (level > 0) {
                for (int i = 0; i < w*h; i++) {
                    double squared = 0;
                    for (int c = 0; c < 3; c++) {
                        double component = (bytes[offset+3*i+c] & 255) / 127.5 - 1;
                        squared += component*component;
                    }
                    if (Math.abs(Math.sqrt(squared) - 1) > Math.sqrt(3) / 255)
                        throw new AssertionError(file + " non-unit normal at level " + level);
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        var build = Path.of(args[0]);
        var profileDir = build.resolve("drp/features/textures");
        boolean filtered = args.length == 2;
        String preset = filtered ? "surfaces.texture_profiles" : "pbr.texture_profiles";
        checkPreset(build, preset);
        var profiles = TextureProfiles.parseFrom(Files.readAllBytes(profileDir.resolve(preset + "c")));
        checkProfile(profiles, "assets/pbr/stone.png", "PBR", true);
        checkProfile(profiles, "assets/pbr/walls/stone.png", "PBR", true);
        checkProfile(profiles, "assets/pbr/sky.hdr", "HDR", false);
        checkProfile(profiles, "assets/ui/pbr/icon.png", "Default", false);
        if (filtered) {
            checkProfile(profiles, "assets/pbr/stone_normal.png", "Normal", true);
            checkProfile(profiles, "assets/pbr/walls/stone_normal.png", "Normal", true);
            checkProfile(profiles, "assets/pbr/leaf_cutout.png", "Cutout", true);
            checkProfile(profiles, "assets/pbr/plants/leaf_cutout.png", "Cutout", true);
            checkProfile(profiles, "assets/pbr/stone_base_color.png", "Color", true);
            checkProfile(profiles, "assets/ui/icon_normal.png", "Default", false);
        }
        checkProfile(profiles, "models/other.ktx2", "Default", false);
        checkProfile(profiles, "examples/sponza/textures/base.png", "PBR", true);

        var model = Model.parseFrom(Files.readAllBytes(build.resolve("examples/sponza/sponza.modelc")));
        var bindings = new HashSet<String>();
        for (var material : model.getMaterialsList())
            for (var texture : material.getTexturesList()) bindings.add(texture.getTexture());
        int count = 0, normals = 0, masks = 0;
        long base = 0, full = 0;
        var folder = Path.of("examples/sponza/textures");
        try (var sources = Files.newDirectoryStream(folder, "*.png")) {
            for (var source : sources) {
                String name = source.getFileName().toString().replace(".png", "");
                String path = "/examples/sponza/textures/" + name;
                boolean mask = Set.of("sponza_01_base_color", "sponza_04_base_color", "sponza_50_base_color").contains(name);
                boolean normal = name.endsWith("_normal");
                String profile = filtered && mask ? "Cutout" : filtered && normal ? "Normal" : "PBR";
                checkProfile(profiles, path.substring(1) + ".png", profile, true);
                if (!bindings.contains(path + ".texturec")) throw new AssertionError("Missing " + name);
                var file = build.resolve(folder).resolve(name + ".texturec");
                var bytes = Files.readAllBytes(file);
                if (mask) masks++;
                if (normal) normals++;
                if (filtered) {
                    var ordinary = Path.of(args[1]).resolve(folder).resolve(name + ".texturec");
                    if (mask || normal) checkFiltered(file, bytes, ordinary, mask);
                    else if (!Arrays.equals(bytes, Files.readAllBytes(ordinary)))
                        throw new AssertionError("Unexpected change to " + name);
                }
                var texture = TextureUtil.textureResourceBytesToTextureImage(bytes).getAlternatives(0);
                int w = texture.getWidth(), h = texture.getHeight();
                int levels = 32 - Integer.numberOfLeadingZeros(Math.max(w, h));
                if (texture.getMipMapSizeCount() != levels)
                    throw new AssertionError(file + " should contain " + levels + " levels");
                for (int i = 0; i < levels; i++) {
                    if (texture.getMipMapDimensions(2*i) != Math.max(w >> i, 1)
                            || texture.getMipMapDimensions(2*i+1) != Math.max(h >> i, 1)
                            || texture.getMipMapSize(i) <= 0)
                        throw new AssertionError(file + " has an invalid level " + i);
                    full += texture.getMipMapSize(i);
                }
                base += texture.getMipMapSize(0);
                count++;
            }
        }
        if (count == 0) throw new AssertionError("Missing Sponza textures");
        if (normals != 20 || masks != 3)
            throw new AssertionError("Expected 20 normal maps and 3 masks in the compiled model");
        System.out.printf("%d complete mip chains, %d base bytes, %d total bytes%n", count, base, full);
    }
}
