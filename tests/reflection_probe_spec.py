"""Run with Blender in background mode. No external scene or GI bake required."""
from pathlib import Path
import struct
import sys
import unittest

import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "reflections"))
import bake
import fit_response
import probe_emission as emission


class ProbeVisibility(unittest.TestCase):
    # Check the receiver fit independently of the probe prefilter levels.
    def test_rgb_response_and_energy_budget(self):
        fit_response.check()

    # Each channel must retain an HDR byte and six response bits across
    # FP16 conversion, including on devices that flush half denormals.
    def test_reflection_payload(self):
        code = np.arange(1 << 14, dtype=np.uint32)
        bits = (113 << 23) + (code << 13)
        target = bits.view(np.float32).astype(np.float16)
        self.assertTrue(np.all(np.isfinite(target)))
        self.assertTrue(np.all(target >= np.finfo(np.float16).tiny))
        np.testing.assert_array_equal(target.astype(np.float32).view(np.uint32), bits)

    def test_ssr_candidates(self):
        self.assertFalse(bake.needs_ssr({}))
        self.assertFalse(bake.needs_ssr({'extensions': {'KHR_materials_emissive_strength': {}}}))
        self.assertTrue(bake.needs_ssr({'extensions': {'KHR_materials_clearcoat': {}}}))
        for material, expected in (({'roughnessFactor': .5}, False), ({'roughnessFactor': .49}, True),
                                   ({'metallicRoughnessTexture': {'index': 0}}, True)):
            self.assertEqual(bake.needs_ssr({'pbrMetallicRoughness': material}), expected)

    def test_capture_priority(self):
        def weight(roughness, metallic):
            return bake.receiver_priority({'pbrMetallicRoughness': {
                'roughnessFactor': roughness, 'metallicFactor': metallic}})
        self.assertEqual(weight(.5, 1), 0)
        self.assertGreater(weight(.1, 0), weight(.3, 0))
        self.assertGreater(weight(.2, 1), weight(.2, 0))

    def test_local_coverage(self):
        eye = (0, 1, 0)
        def probe(mask, extent):
            return eye, struct.pack('<3fI12f', *eye, mask, -2, 0, -2, -extent,
                                    2, 2, 2, extent, -2, 2, .5, .5)
        # One wall on either side. At equal solid angle the glossier one
        # on the right wins the first slot. A room-only box is independent.
        verts = [(x, y, z) for x in (-4, 4) for y, z in ((0, -1), (0, 1), (2, 0))]
        tree = BVHTree.FromPolygons(verts, [(0, 1, 2), (3, 4, 5)], all_triangles=True)
        rays = np.array([(-1., 0., 0.), (1., 0., 0.), (0., 1., 0.)])
        def extend(layout, count):
            return bake.cover_gaps(layout, tree, [0., 2.], rays, count)
        original = [probe(3, 2), probe(1, 5)]
        result = extend(original, 1)
        self.assertEqual(len(result), 3)
        self.assertEqual(result[:-1], original)
        self.assertEqual(result[-1][0], (3., 1., 0.))
        meta = struct.unpack('<3fI12f', result[-1][1])
        self.assertEqual(meta[3], 2)
        self.assertTrue(meta[7] < 4 < meta[11] and meta[12] < 0 < meta[13])
        self.assertTrue(all(meta[4+i] < meta[i] < meta[8+i] for i in range(3)))
        self.assertEqual(extend(original, 7), result + [extend(original, 2)[-1]])
        self.assertEqual(extend(original, 2)[-1][0], (-3., 1., 0.))
        self.assertEqual(extend(original, 0), original)
        self.assertEqual(extend([probe(2, 5)], 7), [probe(2, 5)])
        self.assertEqual(extend([probe(1, 2)], 7), [probe(1, 2)])
        self.assertEqual(len(extend([probe(2, 2)]*7, 7)), 8)

    def test_local_coverage_obstruction(self):
        eye = (0, 1, 0)
        original = [(eye, struct.pack('<3fI12f', *eye, 2, -2, 0, -2, -2, 2, 2, 2, 2, -2, 2, .5, .5))]
        rays = np.array([(1., 0., 0.)])
        wall = [(4, 0, -1), (4, 0, 1), (4, 2, 0)]
        for obstacle in ([(1, 0, -1), (1, 0, 1), (1, 2, 0)],
                         [(3, 0, .05), (3, 2, .05), (3, 1, 1)]):
            tree = BVHTree.FromPolygons(wall+obstacle, [(0, 1, 2), (3, 4, 5)], all_triangles=True)
            self.assertEqual(bake.cover_gaps(original, tree, [], rays, 1), original)

        # The higher-scoring gap has no clearance. Spend the slot on the
        # opposite wall, even with a budget of one.
        other = [(-4, 0, -1), (-4, 0, 1), (-4, 2, 0)]
        trim = [(3, 0, .05), (3, 2, .05), (3, 1, 1)]
        tree = BVHTree.FromPolygons(wall+other+trim, [(0, 1, 2), (3, 4, 5), (6, 7, 8)], all_triangles=True)
        layout = bake.cover_gaps(original, tree, [2.], np.vstack([rays, -rays]), 1)
        self.assertEqual(layout[-1][0], (-3., 1., 0.))

    def test_fit_eye(self):
        # A glossy floor inside the volume. A matte ceiling is the last
        # triangle in the BVH and has no priority entry.
        eye = (0, 1, 0)
        record = struct.pack('<3fI12f', *eye, 3, -2, 0, -2, -2, 2, 2, 2, 2, -2, 2, .5, .5)
        probe = eye, record
        verts = [(-2, y, -2) for y in (0, 2)] + [(2, y, -2) for y in (0, 2)] + [(0, y, 2) for y in (0, 2)]
        tree = BVHTree.FromPolygons(verts, [(0, 2, 4), (1, 3, 5)], all_triangles=True)
        rays = np.array([(0., -1., 0.), (0., 1., 0.)])
        fitted, data = bake.fit_eye(probe, tree, [1.], rays)
        self.assertEqual(fitted, (0., .75, 0.))
        self.assertEqual(fitted, struct.unpack_from('<3f', data))
        self.assertEqual(data[12:], record[12:])
        self.assertEqual(bake.fit_eye(probe, tree, [0.], rays), probe)
        self.assertEqual(bake.fit_eye(probe, tree, [1.], rays[1:]), probe)
        # A different box can see the same surface outside its influence.
        other = bytearray(record)
        struct.pack_into('<f', other, 28, .5)
        outside = eye, bytes(other)
        self.assertEqual(bake.fit_eye(outside, tree, [1.], rays), outside)

    def test_fit_eye_obstruction(self):
        # Two separated views of the floor put their centroid behind a
        # thin obstacle. A ray straight to it must stop the proposed move.
        eye = (0, 1, 0)
        probe = eye, struct.pack('<3fI12f', *eye, 2, -4, 0, -4, -4, 4, 4, 4, 4, -4, 4, .5, .5)
        verts = [(-4, 0, -4), (4, 0, -4), (0, 0, 4),
                 (-.05, .9, -.05), (.05, .9, -.05), (0, .9, .05)]
        rays = np.array([(1., -1., 0.), (-1., -1., 0.)]) / np.sqrt(2)
        faces = [(0, 1, 2), (3, 4, 5)]
        open_tree = BVHTree.FromPolygons(verts, faces[:1], all_triangles=True)
        blocked = BVHTree.FromPolygons(verts, faces, all_triangles=True)
        self.assertLess(bake.fit_eye(probe, open_tree, [1.], rays)[0][1], .9)
        self.assertEqual(bake.fit_eye(probe, blocked, [1.], rays), probe)

    def test_material_aware_levels(self):
        def probe(x):
            return (), struct.pack('<3fI12f', 0, 0, 0, 3, -1, -1, -1, x, 1, 1, 1, x+2, -1, 1, .2, .2)

        probes = [probe(0), probe(2), probe(5)]
        def material(x, r):
            return (x, 0, 0), (x+.5, 1, 0), r

        self.assertEqual(bake.polished_mask(probes, []), 0)
        self.assertEqual(bake.polished_mask(probes, [material(0, .4)]), 0)
        self.assertEqual(bake.polished_mask(probes, [material(.5, .2)]), 2)
        self.assertEqual(bake.polished_mask(probes, [material(1.9, .18)]), 15)
        self.assertEqual(bake.polished_mask(probes, [material(0, .3), material(6, .05)]), 50)
        self.assertEqual(bake.polished_mask([probe(x) for x in range(8)], [material(8.5, 0)]), 3 << 14)
        self.assertEqual(bake.receiver_header([], 32, True), b'RPL8' + bytes(4))

    def test_receiver_bounds(self):
        self.assertEqual(bake.receiver_header([]), b'RPL5' + bytes(4))
        box = (np.array([-.001, 0, -1]), np.array([1.001, 2, 0]))
        for count in (1, 257):
            bounds = bake.receiver_header([box] * count)
            self.assertEqual(struct.unpack('<4sI6i', bounds), (b'RPL5', 1, -1, 0, -64, 65, 128, 0))

    def trace(self, wall=False, flip=False):
        # A floor, an optional partition and a valid sample across the partition.
        vertices = [(-1, -1, 0), (1, -1, 0), (0, 1, 0)]
        faces = [(0, 1, 2)]
        if wall:
            vertices.extend([(.1, -.5, 0), (.1, .5, 0), (.1, 0, 1)])
            faces.append((3, 4, 5))
        tree = BVHTree.FromPolygons(vertices, faces, all_triangles=True)
        nearest = KDTree(9)
        taps = np.zeros((9, 13), dtype=np.float32)
        # The eight closest samples face away. The ninth is on the floor.
        for i in range(9):
            nearest.insert(Vector((.2 if i == 8 else .01 * i, 0, 0)), i)
            taps[i, 5] = 1 if i == 8 and not flip else -1
            taps[i, 12] = .04
        nearest.balance()
        return bake.capture((0, 0, 1), tree, nearest, taps, [(0, 0, -1), (0, 0, 1)])

    def test_weighted_hits(self):
        hits = np.array([[bake.MISS]*64, [0]*64, [7, 65534, 7, bake.MISS]*16,
                         list(range(64)), [bake.MISS]*64], dtype='<u2')
        lengths, refs = bake.weighted_hits(hits)
        np.testing.assert_array_equal(lengths, [0, 1, 2, 64, 0])
        np.testing.assert_array_equal(refs[:3], [64 << 16, (32 << 16) | 7, (16 << 16) | 65534])
        offset = 0
        for row, size in zip(hits, lengths):
            records = refs[offset:offset+size]
            expanded = np.repeat(records & 65535, records >> 16)
            np.testing.assert_array_equal(expanded, np.sort(row[row != bake.MISS]))
            offset += size
        self.assertEqual(offset, len(refs))

    def test_polished_levels(self):
        self.assertEqual(bake.receiver_header([], 32), struct.pack('<4sI', b'RPL7', 0))
        cube = bake.directions(bake.CAPTURE, 0)
        np.testing.assert_array_equal(bake.capture_index(cube[None])[0], np.arange(len(cube)))
        for side in (32, 64):
            axes = bake.directions(side, 1)
            radii = []
            for roughness in bake.POLISHED:
                hits = bake.prefilter(roughness, side)
                self.assertEqual(hits.shape, (6*(side+2)**2, bake.TAPS))
                self.assertTrue(np.all((hits >= 0) & (hits < len(cube))))
                cosine = np.einsum('ij,ikj->ik', axes, cube[hits])
                radii.append(np.arccos(np.clip(cosine, -1, 1)).mean())
            self.assertLess(radii[0], .025)
            self.assertGreater(radii[1], .08)

    def test_nearby_coplanar_patch(self):
        ids, sky, depth = self.trace()
        self.assertEqual(ids.tolist(), [1, bake.MISS])
        self.assertEqual(sky.tolist(), [False, True])
        np.testing.assert_equal(depth, [1., np.inf])

    def test_partition_and_backface_do_not_let_sky_through(self):
        for case in (dict(wall=True), dict(flip=True)):
            ids, sky, depth = self.trace(**case)
            self.assertEqual(ids.tolist(), [bake.MISS, bake.MISS])
            self.assertEqual(sky.tolist(), [False, True])
            np.testing.assert_equal(depth, [1., np.inf])

    def test_depth_cube_range_and_guard(self):
        # A large floor covers -Z and the continuation of that face past its edges.
        vertices = [(-50, -50, 0), (50, -50, 0), (0, 50, 0)]
        tree = BVHTree.FromPolygons(vertices, [(0, 1, 2)], all_triangles=True)
        rays = bake.directions(bake.CAPTURE, 0)
        depth = np.full(len(rays), np.inf)
        below = rays[:, 2] < 0
        depth[below] = -2 / rays[below, 2]
        cube = bake.depth_cube((0, 0, 2), tree, depth)
        self.assertEqual(cube.nbytes, 6*18*18*4)
        self.assertEqual(cube[4].max(), 0)
        z = bake.directions(bake.CAPTURE, 4).reshape(6,18,4,18,4,3)[5,:,:,:,:,2]
        code = 8/(8-2/z)
        for i in (0, 1):
            np.testing.assert_allclose(cube[5,:,:,i]/65535, (code**(i+1)).mean((1,3)), atol=1e-5)

    def test_solid_angle_and_visibility(self):
        # A triangle covering exactly one octant, seen from its front.
        points = np.array([(1, 0, 0), (0, 0, 1), (0, 1, 0)], dtype=float)
        vertices = np.vstack((points, points*.5)).tolist()
        tree = BVHTree.FromPolygons(vertices, [(0, 1, 2)], all_triangles=True)
        blocked = BVHTree.FromPolygons(vertices, [(0, 1, 2), (3, 4, 5)], all_triangles=True)
        triangles = np.column_stack((points, np.zeros((3, 2))))[None]
        color = np.array([3., 1., 0.])
        def flux(bvh, tris, two_sided=False):
            source = (tris, 0, color, two_sided, None, {})
            return emission.visible((0, 0, 0), bvh, [source])[1].sum(axis=0)
        np.testing.assert_allclose(flux(tree, triangles), color*np.pi/2)
        np.testing.assert_allclose(flux(blocked, triangles), 0)
        np.testing.assert_allclose(flux(tree, triangles[:, ::-1]), 0)
        np.testing.assert_allclose(flux(tree, triangles[:, ::-1], True), color*np.pi/2)

    def test_embedded_texture_is_linear_and_top_first(self):
        # A one-column PNG with sRGB red 128 at the top and blue 255 below.
        image = dict(uri='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFw'
                         'AAAADUlEQVR4nGNoYACB/wAEhwGAya55LgAAAABJRU5ErkJggg==')
        pixels = emission._texture(None, None, None, image)
        uv = np.array([[.5, .25], [.5, .75], [.5, .50], [.5, 1.25]])
        rgb = emission.sample_texture(pixels, uv, {})
        red = ((128/255+.055)/1.055)**2.4
        np.testing.assert_allclose(rgb, [[red, 0, 0], [0, 0, 1], [.5*red, 0, .5], [red, 0, 0]], atol=1e-5)

    def test_subpixel_emitter_with_texture_and_strength(self):
        # This source is narrower than a single 64x64 capture ray.
        vertices = np.array([(0, 0, 1), (0, .001, 1), (.001, 0, 1)])
        faces = np.array([[0, 1, 2]])
        tree = BVHTree.FromPolygons(vertices.tolist(), faces.tolist(), all_triangles=True)
        material = dict(emissiveFactor=[.5, 1., 0.], emissiveTexture=dict(index=0, texCoord=1),
                        extensions={'KHR_materials_emissive_strength':dict(emissiveStrength=10)})
        doc = dict(materials=[material], textures=[dict(source=0)])
        primitive = dict(material=0, attributes={'TEXCOORD_1':5})
        cache = {0:np.array([[[.25, .75, .1], [.7, .3, .2]]])}
        def read(index, width):
            self.assertEqual((index, width), (5, 2))
            return np.array([[.25, .5]]*3)
        emitter = emission.collect(None, doc, None, read, primitive, vertices, faces, 0, cache)
        axes = np.array([(0, 0, 1), (0, 0, -1)])
        rgb, source = emission.filtered((0, 0, 0), tree, [emitter], axes, bake.LEVELS)
        self.assertEqual(source.nbytes, len(axes)*8)
        np.testing.assert_allclose(2*source[0, :3].astype(float)/65535-1, [.001/3, .001/3, 1], atol=2e-5)
        self.assertAlmostEqual(8*(65535/int(source[0, 3])-1), 1, places=3)
        self.assertEqual(source[1, 3], 0)
        self.assertTrue(np.all(rgb[:, 0, 0] > 0))
        np.testing.assert_allclose(rgb[:, 0, 1], 6*rgb[:, 0, 0])
        np.testing.assert_allclose(rgb[:, 1], 0)
        self.assertTrue(np.all(np.diff(rgb[:, 0, 0]) < 0))

        # The polished prefilter must preserve this subpixel light. A
        # single tap isolates the solid-angle normalization of its bin.
        rays = np.array([[[.0003, .0003, 1]], [[0., 0., -1]]])
        taps = [bake.capture_index(rays)]
        sharp = bake.polished_emission((0, 0, 0), tree, [emitter], taps)
        width = 2/bake.CAPTURE
        omega = np.arctan2(width**2, np.sqrt(1+2*width**2))
        flux = emission.visible((0, 0, 0), tree, [emitter])[1].sum(axis=0)
        np.testing.assert_allclose(sharp[0, 0]*omega, flux)
        np.testing.assert_allclose(sharp[0, 1], 0)
        np.testing.assert_allclose(bake.polished_emission((0, 0, 0), tree, [], taps), 0)

    def test_shared_exponent(self):
        colors = np.array([[0, 0, 0], [1, .5, 0], [.99999, .5, .25], [65408, 0, 0]])
        words = emission.rgb9e5(colors)
        self.assertEqual(words[0], 0)
        self.assertEqual(words.nbytes, 16)
        for color, word in zip(colors, words.tolist()):
            rgb = np.array([(word >> shift) & 511 for shift in (0, 9, 18)])
            np.testing.assert_allclose(rgb * 2.**((word >> 27)-24), color, atol=.0001)


if __name__ == "__main__":
    result = unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(ProbeVisibility))
    if not result.wasSuccessful():
        raise RuntimeError("Probe visibility checks failed")
