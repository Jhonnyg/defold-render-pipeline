"""Optional offscreen SMAA pixel tests. Requires ModernGL and OpenGL 3.3."""
from pathlib import Path
import struct
import unittest
import zlib

import moderngl as gl

FEATURES = Path(__file__).resolve().parents[1] / "drp/features"
AA = FEATURES / "aa"
SIZE = (97, 81)  # Odd dimensions exercise non-power-of-two texel offsets.
W, H = SIZE


def texture(ctx, size, data=None, linear=False):
    tex = ctx.texture(size, 4, data)
    tex.repeat_x = tex.repeat_y = False
    mode = gl.LINEAR if linear else gl.NEAREST
    tex.filter = mode, mode
    return tex


class SMAA(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ctx = cls.ctx = gl.create_standalone_context()
        cls.addClassCleanup(ctx.release)
        vertex = (FEATURES / "hdr/fullscreen.vp").read_text()
        transfer = (FEATURES / "hdr/tonemap.glsl").read_text()
        packed = (AA / "lookup.lua").read_text().split("local packed = [[")[1].split("]]")[0]
        lookup = texture(ctx, (160, 80), zlib.decompress(bytes.fromhex(packed)), True)
        triangle = ctx.buffer(struct.pack("12f", -1, -1, 0, 0, 3, -1, 2, 0, -1, 3, 0, 2))
        cls.settings = ctx.buffer(reserve=16)
        cls.settings.bind_to_uniform_block(0)
        cls.color = texture(ctx, SIZE)
        cls.edges = texture(ctx, SIZE, linear=True)
        cls.weights = texture(ctx, SIZE)
        cls.result = texture(ctx, SIZE)
        cls.passes = []
        for stage, output, inputs in [
            ("edges", cls.edges, {"aa_color": cls.color}),
            ("weights", cls.weights, {"aa_edges": cls.edges, "aa_lookup": lookup}),
            ("blend", cls.result, {"aa_color": cls.color, "aa_weights": cls.weights}),
        ]:
            shader = (AA / (stage + ".fp")).read_text()
            shader = shader.replace('#include "/drp/features/hdr/tonemap.glsl"', transfer)
            program = ctx.program(vertex_shader=vertex, fragment_shader=shader)
            program["fs_" + stage].binding = 0
            for unit, name in enumerate(inputs):
                program[name].value = unit
            vao = ctx.vertex_array(program, [(triangle, "2f 2f", "position", "texcoord0")])
            cls.passes.append((ctx.framebuffer([output]), vao, list(inputs.values())))

    def draw(self, passes):
        for target, vao, inputs in passes:
            target.use()
            for unit, tex in enumerate(inputs):
                tex.use(unit)
            vao.render()
        result = self.result.read()
        self.assertEqual(self.ctx.error, "GL_NO_ERROR")
        return result

    def render(self, luma, ultra=False):
        pixels = bytearray()
        for y in range(H):
            for x in range(W):
                v = luma(x, y)
                pixels.extend((v, v, v, (x + 3 * y) % 256))
        self.color.write(pixels)
        self.settings.write(struct.pack("4f", 1 / W, 1 / H, 0.05 if ultra else 0.1, 32 if ultra else 16))
        result = self.draw(self.passes)
        self.assertEqual(pixels[3::4], result[3::4], "center alpha changed")
        return pixels[::4], result[::4]

    def test_flat_and_pixel_aligned_edges(self):
        for luma in (lambda x, y: 121, lambda x, y: 255 * (x > 48), lambda x, y: 255 * (y > 40)):
            before, after = self.render(luma)
            self.assertEqual(before, after)
            self.assertFalse(any(self.weights.read()))

    def test_thresholds(self):
        # A contrast of 20/255 falls between the two preset thresholds.
        def step(x, y):
            return 100 + 20 * (x > 48)
        self.render(step)
        self.assertFalse(any(self.edges.read()))
        self.render(step, ultra=True)
        edges = self.edges.read()
        self.assertEqual(edges[::4].count(255), H)
        self.assertFalse(any(edges[1::4]))

    def test_linear_blend(self):
        # Isolate the last pass. One 50% weight toward a white neighbour
        # should yield about 188 in sRGB, with alpha from the black center.
        center = 4 * (W * (H // 2) + W // 2)
        color = bytearray(W * H * 4)
        color[center + 3] = 37
        color[center + 4:center + 8] = bytes([255] * 4)
        weights = bytearray(len(color))
        weights[center + 7] = 128  # Right neighbour's A channel.
        self.settings.write(struct.pack("4f", 1 / W, 1 / H, 0.1, 16))
        self.color.write(color)
        self.weights.write(weights)
        result = self.draw(self.passes[-1:])
        for channel in result[center:center + 3]:
            self.assertAlmostEqual(channel, 188, delta=1)
        self.assertEqual(result[center + 3], 37)

    def test_slopes(self):
        for dx, dy in ((1, 1), (-1, 1), (1, 4), (4, 1)):
            for ultra in (False, True):
                with self.subTest(dx=dx, dy=dy, ultra=ultra):
                    def side(x, y):
                        return dx * (x - W // 2) + dy * (y - H // 2)
                    before, after = self.render(lambda x, y: 255 * (side(x, y) > 0), ultra)
                    changed = [i for i, v in enumerate(after) if v != before[i]]
                    self.assertGreater(len(changed), 24)
                    for i in changed:
                        self.assertLessEqual(abs(side(i % W, i // W)), max(abs(dx), abs(dy)))
                        self.assertTrue(0 < after[i] < 255)


if __name__ == "__main__":
    unittest.main()
