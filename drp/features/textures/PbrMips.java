import com.dynamo.gamesys.proto.ModelProto.ModelDesc;
import com.google.protobuf.TextFormat;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import javax.imageio.ImageIO;

/** Offline PNG to KTX2 baker. Run with the project's Bob jar on the classpath. */
public class PbrMips {
    enum Kind { MASK, NORMAL }

    static int unorm(double value) {
        return (int) Math.round(255 * Math.max(0, Math.min(1, value)));
    }

    private static double linear(double c) {
        return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    }

    private static double srgb(double c) {
        return c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1.0 / 2.4) - 0.055;
    }

    private static double inverseLength(double x, double y, double z) {
        double length = Math.sqrt(x*x + y*y + z*z);
        // A neutral RGB8 triplet and opposing vectors have no reliable direction.
        return length <= 2.0 / 255 ? 0 : 1 / length;
    }

    // Keep an unmodified floating-point pyramid. Scaling alpha or normalizing
    // a stored mip must never feed back into the next level.
    private static void reduce(float[] values, int width, int height) {
        int nextWidth = Math.max(1, width / 2), nextHeight = Math.max(1, height / 2);
        int dx = width > 1 ? 4 : 0, dy = height > 1 ? width * 4 : 0;
        for (int y = 0; y < nextHeight; y++) {
            for (int x = 0; x < nextWidth; x++) {
                int src = 8 * (y * width + x);
                int dst = 4 * (y * nextWidth + x);
                for (int c = 0; c < 4; c++, src++) {
                    values[dst + c] = (values[src] + values[src + dx]
                            + values[src + dy] + values[src + dx + dy]) * 0.25f;
                }
            }
        }
    }

    // One monotonic scale per mip. Pick the rank nearest the original coverage,
    // keeping equal alphas together. Account for rounding to 8 bits on output.
    static double coverageScale(float[] values, int count, double coverage, int threshold) {
        int target = (int) Math.round(coverage * count);
        float[] alpha = new float[count];
        int passing = 0;
        for (int i = 0; i < count; i++) {
            alpha[i] = values[4*i + 3];
            if (unorm(alpha[i]) >= threshold) passing++;
        }
        if (passing == target) return 1;
        Arrays.sort(alpha);
        int cut = count - target;
        if (cut > 0 && cut < count && alpha[cut-1] == alpha[cut]) {
            int low = cut, high = cut;
            while (low > 0 && alpha[low-1] == alpha[cut]) low--;
            while (high < count && alpha[high] == alpha[cut]) high++;
            cut = cut - low < high - cut || (cut - low == high - cut && passing > target) ? low : high;
        }
        if (count - cut == passing) return 1;
        double edge = (threshold - 0.5) / 255;
        if (cut == count) return (edge - 1e-10) / alpha[count-1];
        if (cut == 0) return alpha[0] == 0 ? 1 : (edge + 1e-10) / alpha[0];
        return edge / (0.5 * ((double) alpha[cut-1] + alpha[cut]));
    }

    // On coarse levels equal texel counts can give very different silhouettes
    // between texels. Allow up to 24 codes of bias without changing any pass/fail
    // decisions or the fully transparent/opaque endpoints.
    private static void refine(byte[] rgba, int w, int h, double coverage, double cutoff) {
        int threshold = (int) Math.ceil(255 * cutoff);
        int[] remap = new int[256];
        int lo = -24, hi = 24, best = 0;
        double error = Double.POSITIVE_INFINITY;
        while (lo <= hi) {
            int bias = (lo + hi) >> 1;
            for (int a = 0; a < 256; a++) remap[a] = adjust(a, bias, threshold);
            double delta = bilinearCoverage(rgba, w, h, remap, cutoff) - coverage;
            if (Math.abs(delta) < error || (Math.abs(delta) == error && Math.abs(bias) < Math.abs(best))) {
                best = bias;
                error = Math.abs(delta);
            }
            if (delta < 0) lo = bias + 1;
            else hi = bias - 1;
        }
        for (int p = 3; p < rgba.length; p += 4) rgba[p] = (byte) adjust(rgba[p] & 255, best, threshold);
    }

    private static int adjust(int a, int bias, int threshold) {
        if (a == 0 || a == 255) return a;
        return a < threshold ? Math.max(0, Math.min(threshold-1, a+bias))
                             : Math.min(255, Math.max(threshold, a+bias));
    }

    // Sample a 4x4 grid per texel with the repeating wrap of DRP surface maps.
    private static double bilinearCoverage(byte[] rgba, int w, int h, int[] remap, double cutoff) {
        int passes = 0;
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                int nextX = (x + 1) % w, nextY = (y + 1) % h;
                int a = remap[rgba[4*(y*w + x)+3] & 255];
                int b = remap[rgba[4*(y*w + nextX)+3] & 255];
                int c = remap[rgba[4*(nextY*w + x)+3] & 255];
                int d = remap[rgba[4*(nextY*w + nextX)+3] & 255];
                for (int u = 1; u < 8; u += 2) {
                    int top = (8-u)*a + u*b, bottom = (8-u)*c + u*d;
                    for (int v = 1; v < 8; v += 2) {
                        if ((8-v)*top + v*bottom >= 64*255*cutoff) passes++;
                    }
                }
            }
        }
        return passes / (16.0*w*h);
    }

    static List<byte[]> generate(BufferedImage image, Kind kind, double cutoff) {
        int w = image.getWidth(), h = image.getHeight();
        if (Integer.bitCount(w) != 1 || Integer.bitCount(h) != 1)
            throw new IllegalArgumentException("Use power-of-two dimensions so Bob retains the authored mips");
        boolean mask = kind == Kind.MASK;
        int channels = image.getColorModel().hasAlpha() ? 4 : 3;
        if (mask && channels != 4) throw new IllegalArgumentException("A mask needs an alpha channel");
        if (!(cutoff > 0 && cutoff <= 1)) throw new IllegalArgumentException("Cutoff must be in (0, 1]");
        int threshold = (int) Math.ceil(cutoff * 255);
        int passing = 0;
        long texels = 0;
        for (int x = w, y = h; ; x = Math.max(1, x / 2), y = Math.max(1, y / 2)) {
            texels += (long) x * y;
            if (x == 1 && y == 1) break;
        }
        if (w > 65535 || h > 65535 || texels * 4 > 512L * 1024 * 1024)
            throw new IllegalArgumentException("Texture exceeds the Defold KTX2 import limits");
        float[] values = new float[4*w*h];
        List<byte[]> levels = new ArrayList<>();
        byte[] base = new byte[channels*w*h];
        levels.add(base);
        for (int i = 0; i < w*h; i++) {
            int pixel = image.getRGB(i % w, i / w);
            int r = pixel >> 16 & 255, g = pixel >> 8 & 255, b = pixel & 255, a = pixel >>> 24;
            base[channels*i] = (byte) r;
            base[channels*i+1] = (byte) g;
            base[channels*i+2] = (byte) b;
            if (channels == 4) base[channels*i+3] = (byte) a;
            values[4*i+3] = a / 255f;
            if (mask) {
                if (a >= threshold) passing++;
                // Weight in linear light so invisible background colors cannot bleed into leaves.
                values[4*i]   = (float) (linear(r / 255.0) * values[4*i+3]);
                values[4*i+1] = (float) (linear(g / 255.0) * values[4*i+3]);
                values[4*i+2] = (float) (linear(b / 255.0) * values[4*i+3]);
            } else {
                double x = r / 127.5 - 1, y = g / 127.5 - 1, z = b / 127.5 - 1;
                double inv = inverseLength(x, y, z);
                values[4*i]   = (float) (x * inv);
                values[4*i+1] = (float) (y * inv);
                values[4*i+2] = inv == 0 ? 1 : (float) (z * inv);
            }
        }
        double coverage = (double) passing / (w*h);
        while (w > 1 || h > 1) {
            reduce(values, w, h);
            w = Math.max(1, w / 2);
            h = Math.max(1, h / 2);
            byte[] level = new byte[channels*w*h];
            double scale = mask ? coverageScale(values, w*h, coverage, threshold) : 1;
            for (int i = 0; i < w*h; i++) {
                double x = values[4*i], y = values[4*i+1], z = values[4*i+2], a = values[4*i+3];
                int p = i * channels;
                if (mask) {
                    if (a > 0) {
                        level[p]   = (byte) unorm(srgb(x / a));
                        level[p+1] = (byte) unorm(srgb(y / a));
                        level[p+2] = (byte) unorm(srgb(z / a));
                    }
                } else {
                    double inv = inverseLength(x, y, z);
                    level[p]   = (byte) unorm(0.5 + 0.5 * x * inv);
                    level[p+1] = (byte) unorm(0.5 + 0.5 * y * inv);
                    level[p+2] = (byte) unorm(inv == 0 ? 1 : 0.5 + 0.5 * z * inv);
                }
                if (channels == 4) level[p+3] = (byte) unorm(a * scale);
            }
            if (mask && w*h <= 256*256) refine(level, w, h, coverage, cutoff);
            levels.add(level);
        }
        return levels;
    }

    // KTX2, uncompressed 2D RGB8 / RGBA8. Top-left origin, straight alpha.
    // Bob consumes the authored levels and handles platform compression and Y flip.
    static byte[] ktx2(int w, int h, Kind kind, List<byte[]> levels) {
        boolean mask = kind == Kind.MASK;
        int channels = levels.get(0).length / (w*h);
        int format = mask ? 43 : channels == 3 ? 23 : 37; // RGBA8_SRGB, RGB8_UNORM, RGBA8_UNORM
        int descriptor = 80 + 24 * levels.size(), size = 28 + 16 * channels;
        int alignment = channels == 3 ? 12 : 4;
        int end = descriptor + size;
        int[] offsets = new int[levels.size()];
        for (int i = levels.size() - 1; i >= 0; i--) {
            offsets[i] = (end + alignment - 1) / alignment * alignment;
            end = offsets[i] + levels.get(i).length;
        }
        ByteBuffer data = ByteBuffer.allocate(end).order(ByteOrder.LITTLE_ENDIAN);
        data.put(new byte[] {(byte) 0xab, 'K', 'T', 'X', ' ', '2', '0', (byte) 0xbb, 13, 10, 26, 10});
        data.putInt(format).putInt(1).putInt(w).putInt(h).putInt(0).putInt(0).putInt(1);
        data.putInt(levels.size()).putInt(0).putInt(descriptor).putInt(size);
        data.position(80);
        for (int i = 0; i < levels.size(); i++) {
            int bytes = levels.get(i).length;
            data.putLong(offsets[i]).putLong(bytes).putLong(bytes);
        }
        // Khronos basic data format descriptor, RGBSDA with linear alpha.
        data.putInt(size).putInt(0).putShort((short) 2).putShort((short) (size - 4));
        data.putInt(mask ? 0x020101 : 0x010101).putInt(0).putInt(channels).putInt(0);
        for (int c = 0; c < channels; c++) {
            int channel = c == 3 ? (mask ? 31 : 15) : c;
            data.putShort((short) (8*c)).put((byte) 7).put((byte) channel);
            data.putInt(0).putInt(0).putInt(255);
        }
        for (int i = 0; i < levels.size(); i++) data.position(offsets[i]).put(levels.get(i));
        return data.array();
    }

    static void bake(Path input, Path output, Kind kind, double cutoff) throws IOException {
        BufferedImage image = ImageIO.read(input.toFile());
        if (image == null || image.getColorModel().getNumColorComponents() != 3
                || image.getColorModel().getComponentSize(0) != 8)
            throw new IOException("Expected an 8-bit RGB or RGBA image at " + input);
        byte[] bytes = ktx2(image.getWidth(), image.getHeight(), kind, generate(image, kind, cutoff));
        Files.write(output, bytes, StandardOpenOption.CREATE_NEW);
    }

    private static final Set<String> MASK_MATERIALS = Set.of(
            "/drp/materials/clustered_mask.material", "/drp/materials/compat_mask.material",
            "/drp/features/gi/mask.material", "/drp/features/gi/adaptive_mask.material");

    static Kind kindFor(String material, String sampler) {
        if (sampler.equals("PbrMaterial_normalTexture")) return Kind.NORMAL;
        if (sampler.equals("PbrMetallicRoughness_baseColorTexture") && MASK_MATERIALS.contains(material))
            return Kind.MASK;
        return null;
    }

    // Rewrite individual slots, never every use of a filename. A cutout image
    // may also be used by a transparent material where alpha must stay intact.
    static void bakeModel(Path input, Path output, double cutoff) throws IOException {
        var model = ModelDesc.newBuilder();
        TextFormat.merge(Files.readString(input), model);
        Set<String> written = new HashSet<>();
        for (var material : model.getMaterialsBuilderList()) {
            for (var texture : material.getTexturesBuilderList()) {
                Kind kind = kindFor(material.getMaterial(), texture.getSampler());
                if (kind == null) continue;
                String path = texture.getTexture();
                if (!path.endsWith(".png")) continue;
                Path source = Path.of(path.substring(1)).normalize();
                if (!path.startsWith("/") || source.isAbsolute() || source.startsWith(".."))
                    throw new IOException("Expected a project resource path, got " + path);
                String suffix = kind == Kind.NORMAL ? ".drp-normal.ktx2" : ".drp-mask.ktx2";
                String target = path.substring(0, path.length() - 4) + suffix;
                if (written.add(target)) bake(source, Path.of(target.substring(1)), kind, cutoff);
                texture.setTexture(target);
            }
        }
        if (written.isEmpty()) throw new IOException("No eligible PNG bindings in " + input);
        Files.writeString(output, TextFormat.printer().printToString(model.build()), StandardOpenOption.CREATE_NEW);
        System.out.printf("Baked %d unique surface textures for %s%n", written.size(), input);
    }

    public static void main(String[] args) throws IOException {
        if (args.length < 3 || args.length > 4)
            throw new IllegalArgumentException("Expected normal|mask|model INPUT OUTPUT [CUTOFF]");
        Path in = Path.of(args[1]), out = Path.of(args[2]);
        double cutoff = args.length == 4 ? Double.parseDouble(args[3]) : 0.5;
        if (Files.exists(out)) throw new IOException("Output already exists " + out);
        switch (args[0]) {
            case "normal" -> bake(in, out, Kind.NORMAL, cutoff);
            case "mask" -> bake(in, out, Kind.MASK, cutoff);
            case "model" -> bakeModel(in, out, cutoff);
            default -> throw new IllegalArgumentException("Expected normal, mask or model");
        }
    }
}
