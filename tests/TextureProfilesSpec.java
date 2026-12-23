import com.dynamo.bob.util.TextureUtil;
import com.dynamo.graphics.proto.Graphics.TextureProfiles;
import java.nio.file.Files;
import java.nio.file.Path;

// Run with the same Bob jar used to build the filtering example.
class TextureProfilesSpec {
    static void checkProfile(TextureProfiles profiles, String path, String name, boolean mipmaps) {
        var profile = TextureUtil.getTextureProfileByPath(profiles, path);
        if (profile == null || !profile.getName().equals(name) || profile.getPlatforms(0).getMipmaps() != mipmaps)
            throw new AssertionError(path + " should match " + name);
        if (mipmaps && profile.getPlatforms(0).getPremultiplyAlpha())
            throw new AssertionError(path + " should retain straight alpha");
    }

    public static void main(String[] args) throws Exception {
        var build = Path.of(args[0]);
        var profiles = TextureProfiles.parseFrom(Files.readAllBytes(
                build.resolve("drp/features/textures/pbr.texture_profilesc")));
        checkProfile(profiles, "assets/pbr/stone.png", "PBR", true);
        checkProfile(profiles, "assets/pbr/walls/stone.png", "PBR", true);
        checkProfile(profiles, "assets/pbr/sky.hdr", "HDR", false);
        checkProfile(profiles, "assets/ui/pbr/icon.png", "Default", false);
        checkProfile(profiles, "examples/sponza/textures/base.png", "PBR", true);

        int count = 0;
        long base = 0, full = 0;
        var folder = Path.of("examples/sponza/textures");
        try (var sources = Files.newDirectoryStream(folder, "*.png")) {
            for (var source : sources) {
                var file = build.resolve(folder).resolve(source.getFileName().toString().replace(".png", ".texturec"));
                var texture = TextureUtil.textureResourceBytesToTextureImage(Files.readAllBytes(file)).getAlternatives(0);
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
        System.out.printf("%d complete mip chains, %d base bytes, %d total bytes%n", count, base, full);
    }
}
