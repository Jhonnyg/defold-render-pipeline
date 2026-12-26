"""Experimental relightable probe baker. Run in background Blender, see README.md."""
import argparse
import base64
import json
from pathlib import Path
import struct
import sys
import zlib

import bpy
import numpy as np
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe_emission

SIDE = 16
CAPTURE = 64
TAPS = 64
LEVELS = (.40, .60, .84)
POLISHED = (.05, .20)
MISS = 0xffff


def read_patches(path):
    data = path.read_bytes()
    signature, size = struct.unpack_from('<4sI', data)
    if signature != b'DGZ1':
        raise ValueError('Expected a compressed Lightbaker .giz')
    # Match the checksum of the exact compressed blocks in package.lua.
    tag = size
    pos = 8
    raw = bytearray()
    while pos < len(data):
        length, = struct.unpack_from('<I', data, pos)
        check, = struct.unpack_from('<I', data, pos + length)
        tag = (tag*65599 + length + check) & 0xffffffff
        pos += 4
        raw += zlib.decompress(data[pos:pos+length])
        pos += length
    version, words, count, _ = struct.unpack_from('<4sIII', raw)
    if (pos != len(data) or len(raw) != size or size != 16+4*(words+count)
            or version not in (b'DGI4', b'DGI5') or not 0 < count <= MISS*104):
        raise ValueError('Unsupported GI bake')
    # Probe associations sample the original receivers. Child taps
    # duplicate those positions and would crowd the nearest-neighbour set.
    total, receivers = struct.unpack_from('<I8xI', raw, 20)
    if not 0 < receivers <= total or total*104 != count:
        raise ValueError('Invalid GI receiver range')
    return tag, np.frombuffer(raw, '<f4', receivers*104, 16+4*words).reshape(-1, 13)


def minimum_roughness(material):
    # A texture can lower roughness anywhere on the primitive. Keep unknown
    # shading extensions conservative, including materials with extra lobes.
    pbr = material.get('pbrMetallicRoughness', {})
    if ('metallicRoughnessTexture' in pbr or
            set(material.get('extensions', {})) - {'KHR_materials_emissive_strength'}):
        return 0.0
    return pbr.get('roughnessFactor', 1)


def needs_ssr(material):
    return minimum_roughness(material) < .5


def polished_mask(probes, receivers):
    # Use the same XZ support as gi_box_weight, including the fade region.
    # Bit 2*k selects the 0.05 lobe and bit 2*k+1 selects the 0.20 lobe.
    mask = 0
    for k, (_, record) in enumerate(probes):
        meta = struct.unpack('<3fI12f', record)
        left, right, near, far = meta[7], meta[11], meta[12], meta[13]
        roughness = min((r for lo, hi, r in receivers
                         if lo[0] <= right and hi[0] >= left and lo[2] <= far and hi[2] >= near),
                        default=1)
        if roughness < LEVELS[0]:
            mask |= (3 if roughness < POLISHED[1] else 2) << (2*k)
    return mask


def receiver_header(bounds, polished_side=0, sparse=False):
    # CPU-only envelope around the RPL4 graph. Quantize outwards
    # so both the Lua and native sides can read signed fixed-point bounds.
    if len(bounds) > 256:
        bounds = [(np.min([a for a, _ in bounds], axis=0), np.max([b for _, b in bounds], axis=0))]
    magic = b'RPL8' if sparse else b'RPL7' if polished_side else b'RPL5'
    result = bytearray(struct.pack('<4sI', magic, len(bounds)))
    for lo, hi in bounds:
        result += struct.pack('<6i', *map(int, np.floor(lo*64)), *map(int, np.ceil(hi*64)))
    return result


def receiver_priority(material):
    # Use the same threshold as the screen-space receiver list. Give
    # smooth and metallic surfaces more weight at the same solid angle.
    roughness = minimum_roughness(material)
    metal = material.get('pbrMetallicRoughness', {}).get('metallicFactor', 1)
    return max(0.0, 1.0 - 2*roughness) * (1.0 + 3.0*metal)


def read_mesh(src, priorities=None):
    # The three test exports contain pretransformed, indexed static meshes.
    if src.suffix == '.glb':
        blob = src.read_bytes()
        length, = struct.unpack_from('<I', blob, 12)
        doc = json.loads(blob[20:20+length])
        binary = memoryview(blob)[28+length:]
    else:
        doc = json.loads(src.read_text())
        uri = doc['buffers'][0]['uri']
        binary = base64.b64decode(uri.split(',')[1]) if uri.startswith('data:') else (src.parent/uri).read_bytes()

    def read(index, width):
        a = doc['accessors'][index]
        view = doc['bufferViews'][a['bufferView']]
        dtype = np.dtype({5126:'<f4', 5125:'<u4', 5123:'<u2', 5121:'u1'}[a['componentType']])
        if view.get('buffer', 0) != 0 or 'sparse' in a:
            raise ValueError('Expected dense accessors and one buffer')
        return np.ndarray((a['count'], width), dtype, binary, view.get('byteOffset', 0)+a.get('byteOffset', 0),
                          strides=(view.get('byteStride', width*dtype.itemsize), dtype.itemsize))

    positions, indices, offset = [], [], 0
    glossy = []
    emitters, cache, first = [], {}, 0
    for node in doc['nodes']:
        if 'mesh' not in node:
            if node.get('children'):
                raise ValueError('Flatten scene transforms first')
            continue
        if set(node) - {'name', 'mesh'}:
            raise ValueError('Bake node transforms into world-space vertices first')
        for primitive in doc['meshes'][node['mesh']]['primitives']:
            if primitive.get('mode', 4) != 4:
                raise ValueError('Only triangles are supported')
            vertices = read(primitive['attributes']['POSITION'], 3)
            material = doc['materials'][primitive['material']] if 'material' in primitive else {}
            roughness = minimum_roughness(material)
            if roughness < .5:
                glossy.append((vertices.min(axis=0), vertices.max(axis=0), roughness))
            faces = read(primitive['indices'], 1) if 'indices' in primitive else np.arange(len(vertices))
            faces = faces.astype(np.int32).reshape(-1, 3)
            if priorities is not None and roughness < .5:
                priorities.append((first, first + len(faces), receiver_priority(material)))
            emitter = probe_emission.collect(src, doc, binary, read, primitive, vertices, faces, first, cache)
            if emitter is not None:
                emitters.append(emitter)
            first += len(faces)
            positions.append(vertices)
            indices.append(faces + offset)
            offset += len(vertices)
    return np.concatenate(positions), np.concatenate(indices), emitters, glossy


def acceleration(src, priorities=None):
    verts, triangles, emitters, glossy = read_mesh(src, priorities)
    # Bulk upload avoids a Python object for every vertex in Bistro.
    mesh = bpy.data.meshes.new('Reflection visibility')
    mesh.vertices.add(len(verts))
    mesh.vertices.foreach_set('co', verts.ravel())
    mesh.loops.add(triangles.size)
    mesh.loops.foreach_set('vertex_index', triangles.ravel())
    mesh.polygons.add(len(triangles))
    mesh.polygons.foreach_set('loop_start', np.arange(0, triangles.size, 3, dtype=np.int32))
    mesh.update()
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.collection.objects.link(obj)
    tree = BVHTree.FromObject(obj, bpy.context.evaluated_depsgraph_get())
    bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.meshes.remove(mesh)
    return tree, emitters, glossy


def directions(size, border):
    a = 2*(np.arange(-border, size+border)+.5)/size - 1
    x, y = np.meshgrid(a, a)
    one = np.ones_like(x)
    faces = np.array([(one,y,-x), (-one,y,x), (x,one,-y), (x,-one,y), (x,y,one), (-x,y,-one)])
    ray = faces.transpose(0,2,3,1).reshape(-1,3)
    return ray / np.linalg.norm(ray, axis=1, keepdims=True)


def fit_eye(probe, tree, priorities, rays):
    """Shift a capture toward visible glossy receivers within its authored box."""
    eye, record = probe
    meta = struct.unpack('<3fI12f', record)
    lo, hi = np.array(meta[4:7]), np.array(meta[8:11])
    center = np.array(eye)
    weighted = np.zeros(3)
    total = 0.0
    for ray in rays:
        point, _, face, _ = tree.ray_cast(eye, ray)
        if face is None or face >= len(priorities) or priorities[face] <= 0.0:
            continue
        if not (meta[7] < point.x < meta[11] and meta[12] < point.z < meta[13]):
            continue
        if np.any(point < lo - .001) or np.any(point > hi + .001):
            continue
        # The cubemap corners cover less solid angle than the face centres.
        weight = priorities[face] * max(abs(ray))**3
        weighted += weight * np.asarray(point)
        total += weight
    if total == 0.0:
        return probe
    # Move a fraction of the way. A small or distant target should not
    # displace the authored capture as much as a large polished floor.
    shift = weighted/total - center
    shift *= .25 * min(1.0, total/(.01*len(rays)))
    length = np.linalg.norm(shift)
    if length < .001:
        return probe
    # Never move through geometry or park the eye against a nearby wall.
    clearance = min(.15, .05*min(hi-lo))
    hit = tree.ray_cast(eye, shift/length, length+clearance)[3]
    distance = length if hit is None else min(length, hit-clearance)
    if distance < .001:
        return probe
    candidate = center + shift*(distance/length)
    if tree.find_nearest(candidate, clearance)[2] is not None:
        return probe
    # Reuse the rounded position written into the file during capture.
    packed = struct.pack('<3f', *candidate)
    updated = struct.unpack('<3f', packed)
    if not all(lo[i] < updated[i] < hi[i] for i in range(3)):
        return probe
    return updated, packed + record[12:]


def cover_gaps(probes, tree, priorities, rays, budget):
    """Extend the local layout toward visible surfaces outside its XZ boxes."""
    budget = min(budget, 8-len(probes))
    if budget <= 0:
        return probes
    result = list(probes)
    boxes = []
    hits = []
    for eye, record in probes:
        meta = struct.unpack('<3fI12f', record)
        if not meta[3] & 2:
            continue
        boxes.append((meta[7], meta[11], meta[12], meta[13]))
        for ray in rays:
            point, _, face, _ = tree.ray_cast(eye, ray)
            if face is None:
                continue
            # Rough dielectrics still reflect. Prefer polished receivers
            # when two gaps cover a similar solid angle.
            specular = priorities[face] if face < len(priorities) else 0
            weight = (1 + specular) * max(abs(ray))**3
            hits.append((np.asarray(point), np.asarray(eye), weight, meta[14:16]))
    def score(group):
        return sum(h[2] for h in group)

    while len(result) < len(probes) + budget:
        # Re-score after each addition. Group by the nearest boundary so
        # gaps between authored boxes can also receive their own capture.
        groups = {}
        for hit in hits:
            x, _, z = hit[0]
            gaps = np.array([(l-x, x-r, n-z, z-f) for l, r, n, f in boxes])
            distance = gaps.max(axis=1)
            i = distance.argmin()
            if distance[i] > 0:
                groups.setdefault((i, gaps[i].argmax()), []).append(hit)
        for group in sorted(groups.values(), key=score, reverse=True):
            # Ignore tiny solid angles. A blocked candidate should not
            # consume a slot that another region could use.
            if score(group) < .001*len(rays):
                return result
            probe = gap_capture(tree, group)
            if probe is not None:
                eye, record = probe
                meta = struct.unpack('<3fI12f', record)
                area = (meta[7], meta[11], meta[12], meta[13])
                boxes.append(area)
                result.append(probe)
                print('Added local capture', eye, 'influence', area, 'hits', len(group))
                break
        else:
            break
    return result


def gap_capture(tree, group):
    points = np.stack([h[0] for h in group])
    target = np.average(points, axis=0, weights=[h[2] for h in group])
    # Stay on a known clear ray rather than averaging positions across
    # a wall. Skip isolated geometry and keep the eye clear of trim.
    for index in np.argsort(np.linalg.norm(points-target, axis=1), kind='stable'):
        point, origin, _, fade = group[index]
        candidate = origin + .75*(point-origin)
        eye = struct.unpack('<3f', struct.pack('<3f', *candidate))
        if tree.find_nearest(eye, .15)[2] is None:
            break
    else:
        return None
    # Keep outliers from stretching projection over the whole scene.
    # Influence fades one authored margin beyond the sampled region.
    low, high = np.percentile(points, [1, 99], axis=0)
    lo = np.minimum(low, eye) - .25
    hi = np.maximum(high, eye) + .25
    area = (low[0]-fade[0], high[0]+fade[0], low[2]-fade[1], high[2]+fade[1])
    record = struct.pack('<3fI12f', *eye, 2, *lo, area[0], *hi, *area[1:], *fade)
    return eye, record


def rescue(point, normal, tree, nearest, taps):
    # A thin trim piece or a second wall can occupy all eight nearest slots.
    # Only widen the search for unsupported hits. Require a nearly coplanar,
    # same-facing sample and an unobstructed path along the surface.
    start = point + normal * .008
    for pos, index, distance in nearest.find_n(point, 48):
        sample = taps[index]
        reach = min(1.5, max(.18, 2.5 * float(sample[12])**.5))
        if distance > reach or normal.dot(sample[3:6]) < .8:
            continue
        if abs(normal.dot(pos-point)) > min(.045, .12*reach):
            continue
        delta = pos - point
        if distance > .001 and tree.ray_cast(start, delta.normalized(), distance)[2] is not None:
            continue
        return index // 8
    return MISS


def capture(eye, tree, nearest, taps, rays):
    out = np.full(len(rays), MISS, dtype='<u2')
    sky = np.zeros(len(rays), dtype=bool)
    depth = np.full(len(rays), np.inf)
    hits = recovered = 0
    for i, ray in enumerate(rays):
        point, normal, face, hit_distance = tree.ray_cast(eye, ray)
        if face is None:
            sky[i] = True
            continue
        hits += 1
        # Even an unsupported hit can block light from another surface.
        depth[i] = hit_distance
        if normal.dot(ray) > 0:
            normal.negate()
        # Prefer the same side of the nearest hit, including on thin walls.
        for pos, index, distance in nearest.find_n(point, 8):
            sample = taps[index]
            if normal.dot(sample[3:6]) < .55:
                continue
            reach = min(1.0, max(.10, 1.5*float(sample[12])**.5))
            if distance <= reach and abs(normal.dot(pos-point)) < min(.12, .25*reach):
                out[i] = index // 8
                break
        else:
            out[i] = rescue(point, normal, tree, nearest, taps)
            recovered += int(out[i] != MISS)
    print('Eye', eye, 'matched', int((out != MISS).sum()), 'of', hits, 'hits,',
          len(out)-hits, 'sky,', recovered, 'recovered')
    return out, sky, depth


def depth_cube(eye, tree, depth):
    # Keep the original capture rays. Only the guard band needs new traces.
    step = CAPTURE // SIDE
    size = CAPTURE + 2*step
    cube = np.full((6, size, size), np.inf)
    cube[:, step:-step, step:-step] = depth.reshape(6, CAPTURE, CAPTURE)
    border = np.ones_like(cube, dtype=bool)
    border[:, step:-step, step:-step] = False
    directions_with_border = directions(CAPTURE, step)
    for i in np.flatnonzero(border):
        distance = tree.ray_cast(eye, directions_with_border[i])[3]
        if distance is not None:
            cube.flat[i] = distance
    # Match the angular footprint of the reflection texture. Store the
    # first two moments of bounded inverse range, with zero for sky.
    code = (8 / (8 + cube)).reshape(6, SIDE+2, step, SIDE+2, step)
    moments = np.stack((code.mean((2,4)), (code*code).mean((2,4))), axis=-1)
    return np.rint(65535 * moments).astype('<u2')


def brdf(roughness, f0=.04):
    # Keep the original .04 table in the file for older readers. The
    # runtime fit uses the same integral at both ends of the Fresnel range.
    a2 = roughness**4
    i = np.arange(1024)
    t = (i+.5)/len(i)
    hz = np.sqrt((1-t)/(1+(a2-1)*t))
    hx = np.sqrt(1-hz*hz)*np.cos(i*2.399963229728653)
    nv = (np.arange(128)[:,None]+.5)/128
    vh = np.sqrt(1-nv*nv)*hx + nv*hz
    nl = np.maximum(0, 2*vh*hz-nv)
    f = f0 + (1-f0)*(1-vh)**5
    denom = nl*np.sqrt(nv*nv*(1-a2)+a2) + nv*np.sqrt(nl*nl*(1-a2)+a2)
    return (f*2*nl*vh/(hz*denom)).mean(axis=1).astype('<f4')


def prefilter(roughness, side=SIDE):
    # Equal-weight quadrature of D_GGX(H) * N.L for V=N, sampled in
    # reflected direction space. The cap for each texel includes adjacent faces.
    if roughness < LEVELS[0]:
        # Resolve the .05 peak much narrower than a uniform cosine bin.
        edges = 1 - np.linspace(1., 0., 8193)**3
        mu = (edges[:-1]+edges[1:])*.5
        cdf = np.cumsum(probe_emission.kernel(mu, roughness)*np.diff(edges))
        z = np.interp((np.arange(TAPS)+.5)/TAPS, cdf/cdf[-1], edges[1:])
    else:
        mu = (np.arange(8192)+.5)/8192
        cdf = np.cumsum(probe_emission.kernel(mu, roughness))
        z = np.interp((np.arange(TAPS)+.5)/TAPS, cdf/cdf[-1], mu)
    phi = np.arange(TAPS)*2.399963229728653
    radial = np.sqrt(1-z*z)
    n = directions(side, 1)
    right = np.cross(np.where((np.abs(n[:,1])>.98)[:,None], [1,0,0], [0,1,0]), n)
    right /= np.linalg.norm(right, axis=1, keepdims=True)
    up = np.cross(n, right)
    d = (n[:,None,:]*z[:,None] + right[:,None,:]*(np.cos(phi)*radial)[:,None]
         + up[:,None,:]*(np.sin(phi)*radial)[:,None])
    return capture_index(d)


def capture_index(d):
    axis = np.argmax(abs(d), axis=2)
    x,y,z = (d / np.max(abs(d), axis=2, keepdims=True)).transpose(2,0,1)
    face = axis*2 + (np.choose(axis,[x,y,z])<0)
    u = np.choose(face,[-z,z,x,x,x,-x])
    v = np.choose(face,[y,y,-z,z,y,y])
    def pixel(q):
        return np.clip(((q+1)*(.5*CAPTURE)).astype(int),0,CAPTURE-1)
    return (face*CAPTURE + pixel(v))*CAPTURE + pixel(u)


def weighted_hits(hits):
    # Sort within each texel, then count runs. Misses include both blocked
    # rays and sky. Keep their distinction in the separate sky count.
    rows = np.sort(hits.reshape(-1, TAPS), axis=1)
    first = np.ones_like(rows, dtype=bool)
    first[:, 1:] = rows[:, 1:] != rows[:, :-1]
    starts = np.flatnonzero(first)
    weights = np.diff(starts, append=rows.size).astype('<u4')
    ids = rows[first]
    refs = (weights << 16) | ids
    lengths = (first & (rows != MISS)).sum(axis=1, dtype='<u4')
    return lengths, refs[ids != MISS].astype('<u4')


def polished_emission(eye, tree, emitters, filters):
    # A thin luminous strip can fall between capture rays. Accumulate its
    # visible flux in solid-angle bins before filtering, so the narrow GGX
    # peak never multiplies a single sparse triangle sample directly.
    rays, flux, _ = probe_emission.visible(eye, tree, emitters, fine=True)
    pixels = capture_index(rays[None, :, :])[0]
    cube = np.zeros((6*CAPTURE**2, 3))
    np.add.at(cube, pixels, flux)
    x, y = np.meshgrid(*[np.linspace(-1, 1, CAPTURE+1)]*2)
    area = np.arctan2(x*y, np.sqrt(x*x+y*y+1))
    omega = np.diff(np.diff(area, axis=0), axis=1)
    cube /= np.tile(omega.ravel(), 6)[:, None]
    return np.stack([cube[f].mean(axis=1) for f in filters])


def layout(path):
    rows = [s.split() for s in path.read_text().splitlines() if s.strip() and not s.startswith('#')]
    if rows[0][0] == 'sun':
        rows.pop(0)
    count = int(rows[0][1])
    if not 1 <= count <= 8 or len(rows) != 1+count*3:
        raise ValueError('Expected one to eight probe, box and influence records')
    for i in range(count):
        rec, box, influence = rows[1+3*i:4+3*i]
        eye = tuple(map(float, rec[2:]))
        bounds = tuple(map(float, box[1:]))
        area = tuple(map(float, influence[1:]))
        mask = int(rec[1])
        if (rec[0],box[0],influence[0]) != ('probe','box','influence') or mask not in (1,2,3):
            raise ValueError('Invalid layout')
        if (not np.isfinite(eye+bounds+area).all() or min(area[4:]) <= 0 or area[0] >= area[1]
                or area[2] >= area[3] or not all(bounds[k] < eye[k] < bounds[k+3] for k in range(3))):
            raise ValueError('Invalid probe extents')
        yield eye, struct.pack('<3fI12f', *eye, mask, *bounds[:3], area[0], *bounds[3:], *area[1:])


def main():
    parser = argparse.ArgumentParser()
    for name in ('scene', 'bake', 'layout', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument("--polished-side", type=int, choices=(32, 64), default=0)
    parser.add_argument("--material-aware", action="store_true",
                        help="Allocate polished levels only for overlapping glossy receivers (default side 32)")
    parser.add_argument("--fit-eyes", action="store_true",
                        help="Move capture points toward visible glossy surfaces inside each authored box")
    parser.add_argument("--cover-gaps", type=int, default=0, choices=range(8),
                        help="Add up to this many local probes for uncovered geometry (eight total)")
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:])
    probes = list(layout(args.layout))
    priorities = [] if args.fit_eyes or args.cover_gaps else None
    tree, emitters, glossy = acceleration(args.scene, priorities)
    if priorities is not None:
        # A BVH hit returns the original triangle index. Only glossy
        # primitives need ranges, even on a large matte environment.
        weights = np.zeros(priorities[-1][1] if priorities else 0, dtype=np.float32)
        for start, end, weight in priorities:
            weights[start:end] = weight
        samples = directions(32, 0)
        if args.fit_eyes and glossy:
            probes = [fit_eye(p, tree, weights, samples) for p in probes]
        if args.cover_gaps:
            probes = cover_gaps(probes, tree, weights, samples, args.cover_gaps)
        del weights
    full = (1 << (2*len(probes))) - 1
    mask = polished_mask(probes, glossy) if args.material_aware else full
    side = (args.polished_side or 32) if args.material_aware and mask else 0
    if not args.material_aware:
        side = args.polished_side
    sparse = bool(side and mask != full)
    tag, taps = read_patches(args.bake)
    nearest = KDTree(len(taps))
    for i, sample in enumerate(taps):
        nearest.insert(sample[:3], i)
    nearest.balance()
    rays = directions(CAPTURE, 0)
    filters = np.stack([prefilter(r) for r in LEVELS])
    levels = [(mask >> (2*k)) & 3 if side else 0 for k in range(len(probes))]
    print('Polished level masks', levels, 'side', side)
    filters_by_level = {i: prefilter(r, side) for i, r in enumerate(POLISHED)
                        if any(bits & (1 << i) for bits in levels)}
    sharp_lengths, sharp_refs = [], bytearray()
    sharp_sky, sharp_rgb = bytearray(), bytearray()
    magic = b'RPL4'
    data = bytearray(struct.pack('<4sIII', magic, len(probes), SIDE, tag))
    for r in LEVELS:
        data += brdf(r).tobytes()
    sky_counts = bytearray()
    emission = bytearray()
    depths = bytearray()
    sources = bytearray()
    axes = directions(SIDE, 1)
    for (eye, record), bits in zip(probes, levels):
        sharp = [f for i, f in filters_by_level.items() if bits & (1 << i)]
        ids, sky, depth = capture(eye, tree, nearest, taps, rays)
        depths += depth_cube(eye, tree, depth).tobytes()
        data += record
        data += ids[filters].tobytes()
        # Keep the entire 16-bit patch range. A separate count per texel
        # distinguishes escaped rays from misses on unsupported geometry.
        sky_counts += sky[filters].sum(axis=-1, dtype=np.uint8).tobytes()
        if emitters:
            rgb, source = probe_emission.filtered(eye, tree, emitters, axes, LEVELS)
            emission += probe_emission.rgb9e5(rgb).tobytes()
            sources += source.tobytes()
        for f in sharp:
            lengths, refs = weighted_hits(ids[f])
            sharp_lengths.append(lengths)
            sharp_refs += refs.tobytes()
            sharp_sky += sky[f].sum(axis=-1, dtype=np.uint8).tobytes()
        if sharp and emitters:
            radiance = polished_emission(eye, tree, emitters, sharp)
            sharp_rgb += probe_emission.rgb9e5(radiance).tobytes()
    data += sky_counts
    flags = int(bool(emitters))
    if side:
        flags |= 2 | (side << 8)
        if sparse:
            flags |= mask << 16
    data += struct.pack('<I', flags)
    data += depths
    data += emission
    data += sources
    # Preserve the offsets of the three base lobes, depth and sources.
    if side:
        data += sharp_sky
        data += sharp_rgb
        # The sentinel ends the last list. Empty lists repeat an offset.
        offsets = np.cumsum(np.concatenate(([0], *sharp_lengths)), dtype='<u4')
        data += offsets.tobytes()
        data += sharp_refs
    header = receiver_header([(lo, hi) for lo, hi, _ in glossy], side, sparse)
    args.output.write_bytes(header + data)
    print(header[:4].decode(), args.output, len(header) + len(data), 'bytes,', len(glossy), 'potential glossy receivers')


if __name__ == '__main__':
    main()
