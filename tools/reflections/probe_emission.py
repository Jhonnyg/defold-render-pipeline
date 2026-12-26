"""Integrate visible glTF emitters over the rough reflection lobes."""
import base64
from pathlib import Path
import tempfile
from urllib.parse import unquote

import bpy
import numpy as np


def _read_pixels(path):
    # Read the stored channels without premultiplication or color management.
    # Byte images can expose encoded RGB through Blender's float pixel API.
    image = bpy.data.images.load(str(path), check_existing=False)
    try:
        image.alpha_mode = 'CHANNEL_PACKED'
        image.colorspace_settings.name = 'Non-Color'
        w, h = image.size
        if not w or not h:
            raise ValueError(f'Cannot decode emissive texture {path}')
        pixels = np.empty(w*h*4, np.float32)
        image.pixels.foreach_get(pixels)
        # glTF emissive textures start at the top left. Linearize before filtering.
        rgb = pixels.reshape(h, w, 4)[::-1, :, :3]
        return np.where(rgb <= .04045, rgb/12.92, ((rgb+.055)/1.055)**2.4)
    finally:
        bpy.data.images.remove(image)


def _texture(src, doc, binary, image):
    uri = image.get('uri', '')
    if uri and not uri.startswith('data:'):
        return _read_pixels(src.parent / unquote(uri))
    if uri:
        data = base64.b64decode(uri.split(',', 1)[1])
    else:
        view = doc['bufferViews'][image['bufferView']]
        start = view.get('byteOffset', 0)
        data = binary[start:start+view['byteLength']]
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / 'emissive'
        path.write_bytes(data)
        return _read_pixels(path)


def _wrap(i, size, mode):
    if mode == 33071:  # CLAMP_TO_EDGE
        return np.clip(i, 0, size-1)
    if mode == 33648:  # MIRRORED_REPEAT
        i = i % (2*size)
        return np.minimum(i, 2*size-1-i)
    return i % size


def sample_texture(pixels, uv, sampler):
    h, w = pixels.shape[:2]
    coord = uv * (w, h) - .5
    i = np.floor(coord).astype(int)
    u, v = (coord-i).T[:, :, None]
    x0, x1 = _wrap(i[:, 0] + np.array([[0], [1]]), w, sampler.get('wrapS'))
    y0, y1 = _wrap(i[:, 1] + np.array([[0], [1]]), h, sampler.get('wrapT'))
    a = pixels[y0, x0]*(1-u) + pixels[y0, x1]*u
    b = pixels[y1, x0]*(1-u) + pixels[y1, x1]*u
    return a*(1-v) + b*v


def collect(src, doc, binary, read, primitive, vertices, faces, first, cache):
    if 'material' not in primitive:
        return None
    mat = doc['materials'][primitive['material']]
    strength = mat.get('extensions', {}).get('KHR_materials_emissive_strength', {})
    color = np.asarray(mat.get('emissiveFactor', [0, 0, 0]), float) * strength.get('emissiveStrength', 1)
    if color.shape != (3,) or not np.isfinite(color).all() or np.any(color < 0):
        raise ValueError('Invalid emissive material')
    if not color.any():
        return None
    uv = np.zeros((len(vertices), 2))
    pixels, sampler = None, {}
    info = mat.get('emissiveTexture')
    if info:
        texture = doc['textures'][info['index']]
        key = texture['source']
        if key not in cache:
            cache[key] = _texture(src, doc, binary, doc['images'][key])
        pixels = cache[key]
        if 'sampler' in texture:
            sampler = doc['samplers'][texture['sampler']]
        transform = info.get('extensions', {}).get('KHR_texture_transform', {})
        channel = transform.get('texCoord', info.get('texCoord', 0))
        uv = read(primitive['attributes'][f'TEXCOORD_{channel}'], 2)
        if uv.dtype.kind == 'u':
            uv = uv.astype(float) / np.iinfo(uv.dtype).max
        angle = transform.get('rotation', 0)
        c, s = np.cos(angle), np.sin(angle)
        uv = (uv * transform.get('scale', [1, 1])) @ np.array([[c, s], [-s, c]])
        uv += transform.get('offset', [0, 0])
        if np.all(pixels == pixels[0, 0]):
            color *= pixels[0, 0]
            pixels = None
    triangles = np.column_stack((vertices, uv))[faces]
    return triangles, first, color, mat.get('doubleSided', False), pixels, sampler


def _samples(triangles, ids, textured, fine=False):
    # Integrate small lights directly, even when they fall between cube
    # rays. Subdivide large or textured faces to resolve partial visibility.
    last = 8 if fine else 6
    for level in range(last+1):
        p = triangles[:, :, :3]
        d = p / np.maximum(np.linalg.norm(p, axis=2, keepdims=True), 1e-12)
        split = np.max(np.ptp(d, axis=1), axis=1) > (.006 if fine else .04)
        if textured:
            split |= np.max(np.ptp(triangles[:, :, 3:], axis=1), axis=1) > .125
        if level == last or not split.any():
            yield triangles, ids, d
            return
        if not split.all():
            yield triangles[~split], ids[~split], d[~split]
        a, b, c = triangles[split].transpose(1, 0, 2)
        ab, bc, ca = (a+b)*.5, (b+c)*.5, (c+a)*.5
        triangles = np.stack(((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)))
        triangles = triangles.transpose(0, 2, 1, 3).reshape(-1, 3, 5)
        ids = np.tile(ids[split], 4)


def visible(eye, tree, emitters, fine=False):
    directions, flux, distances = [], [], []
    for triangles, first, color, two_sided, pixels, sampler in emitters:
        relative = triangles.copy()
        relative[:, :, :3] -= eye
        ids = np.arange(first, first+len(relative))
        for tri, faces, unit in _samples(relative, ids, pixels is not None, fine):
            # Solid angle of a spherical triangle. Integrate radiance once,
            # with no extra inverse-square term or lamp light injection.
            a, b, c = unit.transpose(1, 0, 2)
            det = (a*np.cross(b, c)).sum(axis=1)
            denom = 1 + (a*b + b*c + c*a).sum(axis=1)
            omega = 2*np.arctan2(abs(det), denom)
            valid = np.abs(det) > 1e-15 if two_sided else det < -1e-15
            centers = tri.mean(axis=1)
            rays = centers[:, :3]
            seen = [i for i in np.flatnonzero(valid)
                    if tree.ray_cast(eye, rays[i])[2] == faces[i]]
            if not seen:
                continue
            radiance = color
            if pixels is not None:
                radiance = color * sample_texture(pixels, centers[seen, 3:], sampler)
            distance = np.linalg.norm(rays[seen], axis=1)
            directions.append(rays[seen] / distance[:, None])
            distances.append(distance)
            flux.append(radiance * omega[seen, None])
    if not flux:
        return np.empty((0, 3)), np.empty((0, 3)), np.empty(0)
    return np.concatenate(directions), np.concatenate(flux), np.concatenate(distances)


def kernel(mu, roughness):
    return mu / (1 + (roughness**4-1)*(.5+.5*mu))**2


def filtered(eye, tree, emitters, axes, levels):
    rays, flux, distances = visible(eye, tree, emitters)
    print('Emission', eye, len(rays), 'visible samples, integrated RGB', flux.sum(axis=0))
    # Normalize over the whole hemisphere, including non-emitting directions.
    mu = (np.arange(8192)+.5)/8192
    norm = np.array([2*np.pi*kernel(mu, r).mean() for r in levels])
    result = np.zeros((len(levels), len(axes), 3))
    # A bulb can be smaller than a depth texel. Keep a separate lighting
    # direction and harmonic distance for the broadest lobe. The mean
    # direction's length measures agreement between multiple sources.
    energy = flux @ np.array([.2126, .7152, .0722])
    moments = np.zeros((len(axes), 4))
    samples = np.column_stack((rays, 1 / np.maximum(distances, 1e-5)))
    for i in range(0, len(rays), 256):
        cosine = np.clip(axes @ rays[i:i+256].T, 0, 1)
        for j, r in enumerate(levels):
            weight = kernel(cosine, r)
            result[j] += weight @ flux[i:i+256]
            if j == len(levels)-1:
                moments += (weight * energy[i:i+256]) @ samples[i:i+256]
    total = result[-1] @ np.array([.2126, .7152, .0722])
    moments /= np.maximum(total[:, None], 1e-15)
    moments[:, :3] = .5 + .5*moments[:, :3]
    moments[:, 3] = 8*moments[:, 3] / (1 + 8*moments[:, 3])
    source = np.rint(np.clip(moments, 0, 1)*65535).astype('<u2')
    return result / norm[:, None, None], source


def rgb9e5(rgb):
    # Match gi_decode_rgb. Round the exponent up if the mantissa would overflow.
    if not np.isfinite(rgb).all():
        raise ValueError('Non-finite emission')
    rgb = np.clip(rgb, 0, 65408)
    exponent = np.frexp(np.maximum(rgb.max(axis=-1), 2**-16))[1]+15
    scale = np.exp2(24.-exponent)
    mantissa = np.floor(rgb*scale[..., None] + .5)
    bump = (mantissa.max(axis=-1) > 511) & (exponent < 31)
    exponent += bump
    m = np.floor(rgb*np.exp2(24.-exponent[..., None]) + .5).astype('<u4')
    return (m[..., 0] | (m[..., 1] << 9) | (m[..., 2] << 18) |
            (exponent.astype('<u4') << 27)).astype('<u4')
