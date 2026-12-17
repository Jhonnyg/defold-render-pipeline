"""Bake sky visibility and textured diffuse samples for irradiance volumes."""
import math
import bpy
import numpy as np
from mathutils import Vector
import geometry


def load_map(path):
    image = bpy.data.images.load(str(path.resolve()), check_existing=False)
    try:
        # Blender exposes the linear pixels bottom-up. glTF uses top-left UVs.
        w, h = image.size
        pixels = np.empty(4*w*h, dtype=np.float32)
        image.pixels.foreach_get(pixels)
        return pixels.reshape(h,w,4)[::-1,:,:3].copy()
    finally:
        bpy.data.images.remove(image)


def sample_map(pixels, coords):
    h,w = pixels.shape[:2]
    # Prefilter over a small footprint so a single vein cannot tint a patch.
    scale = 8
    if w%scale == h%scale == 0:
        pixels = pixels.reshape(h//scale,scale,w//scale,scale,3).mean(axis=(1,3))
        h,w = pixels.shape[:2]
    xy = coords*(w,h)-.5
    i = np.floor(xy).astype(np.int32)
    fx,fy = np.split(xy-i,2,axis=1)
    x,y = i[:,0]%w,i[:,1]%h
    a = pixels[y,x]*(1-fx) + pixels[y,(x+1)%w]*fx
    b = pixels[(y+1)%h,x]*(1-fx) + pixels[(y+1)%h,(x+1)%w]*fx
    return a*(1-fy)+b*fy


def reflectance(src, faces, hits):
    # BVH triangle order matches geometry.geometry. Interpolate the UV on
    # the full-resolution mesh, even though transport uses clustered geometry.
    colors = np.zeros_like(hits)
    maps = {}
    start = 0
    for v,tri,uv,factor,name in geometry.geometry(src,surfaces=True):
        mask = (faces>=start) & (faces<start+len(tri))
        idx = tri[faces[mask]-start]
        start += len(tri)
        colors[mask] = factor
        if not name or not len(idx):
            continue
        if name not in maps:
            maps[name] = load_map(name)
        a,b,c = v[idx].astype(np.float64).transpose(1,0,2)
        ab,ac,d = b-a,c-a,hits[mask]-a
        def dot(u,v):
            return np.einsum('ij,ij->i',u,v)
        xx,xy,yy = dot(ab,ab),dot(ab,ac),dot(ac,ac)
        dx,dy = dot(ab,d),dot(ac,d)
        det = np.maximum(1e-20,xx*yy-xy*xy)
        u,w = ((dx*yy-dy*xy)/det)[:,None],((dy*xx-dx*xy)/det)[:,None]
        ta,tb,tc = uv[idx].transpose(1,0,2)
        st = ta+(tb-ta)*u+(tc-ta)*w
        colors[mask] *= sample_map(maps[name],st)
    assert np.all((faces>=0)&(faces<start)) and np.isfinite(colors).all()
    return np.clip(colors,0,1)


def pack_rgb(values):
    rgb = np.rint(values*255).astype('<u4')
    return rgb[...,0] | (rgb[...,1]<<8) | (rgb[...,2]<<16)


def bake(src, tree, pts):
    # Sixteen cosine-weighted rays for each of the eight taps. Store the
    # mean direction of the escaping rays and their count in one uint.
    # A short mean reduces the sun-facing lobe for widely dispersed hits.
    total = len(pts)*8
    faces = np.empty(total,np.int32)
    hits = np.empty((total,3),np.float32)
    sky = np.zeros(total,'<u4')
    directions = []
    for k in range(128):
        r = math.sqrt((k+.5)/128)
        a = k*2.39996323
        directions.append(Vector((r*math.cos(a),r*math.sin(a),math.sqrt(1-r*r))))
    for i,tap in enumerate(pts.reshape(-1,13)):
        p,n = Vector(tap[:3]),Vector(tap[3:6])
        hit,g,face,_ = tree.find_nearest(p)
        if g.dot(n)<.45:
            # At a thin wall, prefer a contact on the side facing the sample.
            h2,g2,f2,_ = tree.ray_cast(p+.22*n,-n,.44)
            if h2 is not None and g2.dot(n)>g.dot(n):
                hit,g,face = h2,g2,f2
        faces[i],hits[i] = face,hit
        normal = g if g.dot(n)>.45 else n
        origin = hit+.024*normal
        rot = normal.to_track_quat('Z','Y')
        moment = Vector((0,0,0))
        count = 0
        for k in range(i%8,128,8):
            ray = rot @ directions[k]
            if tree.ray_cast(origin,ray)[0] is None:
                moment += ray
                count += 1
        if count:
            x,y,z = (round(127*t/count)+128 for t in moment)
            sky[i] = x | y<<8 | z<<16 | count<<24
    colors = reflectance(src,faces,hits).reshape(-1,8,3)
    words = np.empty((len(pts),17),'<u4')
    words[:,:8] = pack_rgb(colors)
    words[:,8:16] = sky.reshape(-1,8)
    words[:,16] = pack_rgb(colors.mean(axis=1))
    print('Directional patches',len(pts),'sky taps',np.count_nonzero(sky),'mean albedo',colors.mean((0,1)),flush=True)
    return words.tobytes()
