"""Bake visibility for a bounded actor volume against the actual static scene in Blender."""
import math, random, struct, sys, zlib
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import geometry
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

def trailer(path, directional):
    # The last four bytes of each zlib block hold its Adler-32 checksum.
    data = Path(path).read_bytes()
    signature,tag = struct.unpack_from('<4sI',data)
    assert signature == b'DGZ1'
    off = 8
    while off < len(data):
        length, = struct.unpack_from('<I',data,off)
        check, = struct.unpack_from('<I',data,off+length)
        tag = (tag*65599 + length + check) % 2**32
        off += 4+length
    assert off == len(data)
    return struct.pack('<4sII',b'DGV1',int(directional),tag)


def samples(path):
    data = Path(path).read_bytes()
    signature,n = struct.unpack_from('<4sI',data)
    assert signature == b'DGZ1'
    off = 8
    raw = bytearray()
    while off<len(data):
        length, = struct.unpack_from('<I',data,off)
        off+=4
        raw += zlib.decompress(data[off:off+length])
        off+=length
    tag,nwords,ns,_=struct.unpack_from('<4sIII',raw)
    assert len(raw)==n and tag==b'DGI4'
    total,receivers=struct.unpack_from('<I8xI',raw,20)
    if not 0 < receivers <= total or ns != total*104:
        raise ValueError('Invalid GI receiver range')
    return np.frombuffer(raw,'<f4',count=ns,offset=16+4*nwords).reshape(-1,8,13),receivers

def cast_geometry(src):
    pts=[]; faces=[]
    for _,v,f in geometry.geometry(src):
        faces.extend((f+len(pts)).tolist())
        pts.extend(v.tolist())
    return BVHTree.FromPolygons(pts,faces,all_triangles=True)

def tracks(tree, path):
    # Deterministic swept paths. Use a protected lane through the arch.
    rng=random.Random(741)
    anchors=[]
    def add(x,y,z,r,amp,phase):
        extent=amp+r+.04
        if tree.find_nearest((x,y,z),extent)[0] is not None:return
        if any(math.dist((x,y,z),a[:3]) < extent+a[3]+a[4] for a in anchors):return
        anchors.append((x,y,z,r,amp,phase))
    for i in range(3):
        add((i-1)*.86, .52+i*.45, .0,.178,.49,i*2.15)
    for i in range(25000):
        if len(anchors)==100: break
        z=rng.uniform(-5.,3.45)
        x=rng.uniform(-3.78,3.78)
        y=rng.uniform(.36,2.38)
        r=rng.uniform(.118,.182)
        if abs(x) > (5.52-z)*.70:continue
        a=rng.uniform(.075,.17)
        if i%3==1:
            ground=tree.ray_cast((x,y,z),(0,-1,0),5)[0]
            if ground is None:continue
            y=ground.y+r+a+.06
        add(x,y,z,r,a,rng.random()*6.28)
    assert len(anchors)==100
    path.write_text('return {\n'+''.join('    {'+','.join('%.6f'%x for x in a)+'},\n' for a in anchors)+'}\n')

def write_volume(src,bake_path,tree,output,*,origin,step,dims,fixtures=(),directional=False):
    """Write DGV1 visibility data for a mesh and its matching DGI4 transfer bake."""
    if len(dims)!=3 or min(dims)<2 or math.prod(dims)>65535 or not math.isfinite(step) or step<=0:
        raise ValueError('Invalid volume dimensions or spacing')
    if len(fixtures)>3 or (directional and fixtures):
        raise ValueError('Only standard volumes support up to three fixture visibility bits')
    # Keep directional terms for every transport row, but associate
    # free-space hits with the original receivers exactly once.
    pts,receivers=samples(bake_path)
    # Associate each visible first hit with a nearby source quadrature point.
    kd=KDTree(receivers*8)
    for i,p in enumerate(pts[:receivers,:,:3].reshape(-1,3)): kd.insert(p,i)
    kd.balance()
    normals=[Vector(n) for n in pts[:,:,3:6].reshape(-1,3)] if directional else []
    def source(hit,n):
        _,q,_=kd.find(hit)
        # Thin steps and lintels often have two opposing surfaces closer
        # than the clustered mesh spacing. Prefer the side the ray saw.
        if directional and normals[q].dot(n)<.7:
            candidates=kd.find_n(hit,8)
            q=min(candidates,key=lambda item:item[2]+.35*(1-normals[item[1]].dot(n)))[1]
        return q//8

    dirs=[]
    for i in range(96):
        y=1-(2*i+1)/96
        a=i*2.39996323
        r=math.sqrt(1-y*y)
        dirs.append(Vector((r*math.cos(a),y,r*math.sin(a))))
    bins=[Vector((j%3-1,(j//3)%3-1,j//9-1)).normalized() for j in range(27)]
    table=[]
    for z in range(dims[2]):
        for y in range(dims[1]):
            for x in range(dims[0]):
                p=Vector(origin)+step*Vector((x,y,z))
                rays=[]; bad=0
                for d in dirs:
                    hit,n,face,dist=tree.ray_cast(p,d)
                    if hit is None:
                        rays.append(0xffffffff)
                    elif n.dot(d)>.0001:
                        bad+=1
                        rays.append(0xfffffffe)
                    else:
                        rays.append(source(hit,n))
                # The nearest-surface mode selects the closest of the eight
                # surrounding sites' candidates at the receiver center.
                pos,index,_=kd.find(p)
                valid=bad<32 and tree.find_nearest(p,.035)[0] is None
                mask=0
                for i,light in enumerate(fixtures):
                    v=Vector(light)-p
                    if tree.ray_cast(p,v.normalized(),v.length-.01)[0] is None:mask|=1<<i
                row=bytearray(struct.pack('<III3f',index//8,valid,mask,*pos))
                for i,d in enumerate(bins):
                    dist=tree.ray_cast(p,d,2*step)[-1] if i!=13 else None
                    row+=struct.pack('<f',dist if dist is not None else 2*step)
                row+=struct.pack('<96I',*rays)
                assert len(row)==129*4
                table.append(row)
    with Path(output).open('wb') as out:
        out.write(struct.pack('<4I4f',*dims,len(pts),*origin,step))
        out.writelines(table)
        if directional:
            import patches
            out.write(patches.bake(src,tree,pts))
        out.write(trailer(bake_path,directional))
    print(len(pts),'patches',len(table),'sites',sum(t[4] for t in table),'valid',flush=True)

def bake_gallery(src,giz,folder):
    tree=cast_geometry(src)
    tracks(tree,folder/'paths.lua')
    write_volume(src,giz,tree,folder/'visibility.bin',origin=(-4.,.12,-5.5),step=.5,dims=(17,7,23),
                 fixtures=[(-.62,4.32,-3.15),(2.8,3.54,2.38),(-1.88,3.58,2.64)])


if __name__=='__main__':
    src,giz,folder=sys.argv[sys.argv.index('--')+1:]
    bake_gallery(src,giz,Path(folder))
