import java.awt.image.BufferedImage;
import java.util.Arrays;

class PbrMipsSpec {
    static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    static BufferedImage row(int... pixels) {
        var image = new BufferedImage(pixels.length, 1, BufferedImage.TYPE_INT_ARGB);
        image.setRGB(0, 0, pixels.length, 1, pixels, 0, pixels.length);
        return image;
    }

    static void masks() {
        var leaf = row(0xff00ff00, 0x00ff0000, 0xff00ff00, 0xff00ff00);
        var chain = PbrMips.generate(leaf, PbrMips.Kind.MASK, 0.5);
        check(chain.size() == 3 && chain.get(2).length == 4, "Rectangular mip tail");
        check((chain.get(0)[4] & 255) == 255, "Base level must retain transparent RGB");
        check(chain.get(1)[0] == 0 && (chain.get(1)[1] & 255) == 255, "Invisible red leaked into green");
        var gray = PbrMips.generate(row(0xff000000, 0xffffffff), PbrMips.Kind.MASK, 0.5).get(1);
        check((gray[0] & 255) == 188 && (gray[3] & 255) == 255, "Linear-light color filtering");

        // A 0.75 cutoff would reject both pairs after ordinary averaging.
        var alpha = row(0xff000000, 0x50000000, 0xff000000, 0x00000000);
        var mip = PbrMips.generate(alpha, PbrMips.Kind.MASK, 0.75).get(1);
        check((mip[3] & 255) >= 192 && (mip[7] & 255) < 192, "Custom cutoff");
        var tied = PbrMips.generate(row(0xff000000, 0, 0, 0xff000000), PbrMips.Kind.MASK, 0.5);
        check(tied.get(1)[3] == tied.get(1)[7], "Identical footprints must stay identical");
        for (int color : new int[]{0, 0xffffffff}) {
            var flat = PbrMips.generate(row(color, color), PbrMips.Kind.MASK, 0.5);
            check(flat.get(1)[3] == (byte) color, "Constant coverage");
        }
    }

    static void normals() {
        // The first pair cancels. Its stored +Z fallback must not bias the final +X.
        var image = row(0xff008080, 0x00ff7f7f, 0xffff8080, 0xffff8080);
        var chain = PbrMips.generate(image, PbrMips.Kind.NORMAL, 0.5);
        check(Arrays.equals(Arrays.copyOf(chain.get(1), 4), new byte[]{-128, -128, -1, -128}),
                "Opposing normals need a flat fallback and independently averaged alpha");
        check((chain.get(2)[0] & 255) == 255 && (chain.get(2)[2] & 255) == 128, "Direction drift");
        var vertical = new BufferedImage(1, 2, BufferedImage.TYPE_INT_RGB);
        vertical.setRGB(0, 0, 0xff8080);
        vertical.setRGB(0, 1, 0x80ff80);
        var mip = PbrMips.generate(vertical, PbrMips.Kind.NORMAL, 0.5).get(1);
        check(mip.length == 3 && (mip[0] & 255) == 218 && mip[0] == mip[1], "Normalized XY diagonal");
    }

    public static void main(String[] args) {
        masks();
        normals();
        String base = "PbrMetallicRoughness_baseColorTexture";
        String mask = "/drp/materials/clustered_mask.material";
        check(PbrMips.kindFor(mask, base) == PbrMips.Kind.MASK, "Cutout");
        check(PbrMips.kindFor("/drp/materials/clustered_transparent.material", base) == null, "Blended alpha");
        check(PbrMips.kindFor("/drp/materials/compat_opaque.material", base) == null, "Opaque color");
        check(PbrMips.kindFor(mask, "PbrMaterial_normalTexture") == PbrMips.Kind.NORMAL, "Normal");
        check(PbrMips.kindFor(mask, "PbrMetallicRoughness_metallicRoughnessTexture") == null, "Data");
        try {
            PbrMips.generate(row(0, 0, 0), PbrMips.Kind.MASK, 0.5);
            throw new AssertionError("Should reject a size Bob would resample");
        } catch (IllegalArgumentException expected) {
            check(expected.getMessage().contains("power-of-two"), "Wrong size error");
        }
        System.out.println("PbrMipsSpec passed");
    }
}
