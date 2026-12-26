"""Generate the shared world-space glTF geometry for Defold and Cycles."""
import json
import math
from pathlib import Path
import struct
import zlib

DIR = Path(__file__).parent / "studio"
ROUGHNESS = (.05, .2, .4, .6, .9)
ROWS = [
    ("Porcelain", (.8, .8, .8), 0),
    ("Silver", (.972, .96, .915), 1),
    ("Gold", (1, .71, .29), 1),
]
RADIUS = .5
PITCH = -.07
EYE = (0, 2.12, 7.6)
DETAIL_EYE = (0, 1.10, 6.9)
DETAIL_PITCH = -.165
FOV = .61
SKY = (.79, .84, .94)


def center(row, col):
    return ((col - 2) * 1.34, 3.16 - row * 1.24, 0)


def rib_normal():
    # Tangent-space waves on the two outer wall panels.
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))
    pixels = bytearray()
    for x in range(128):
        angle = .42 * math.sin((x + .5) * math.tau / 32)
        pixels.extend((round(127.5 * (1 + math.sin(angle))), 128, round(127.5 * (1 + math.cos(angle)))))
    header = struct.pack('>IIBBBBB', 128, 16, 8, 2, 0, 0, 0)
    data = zlib.compress((b'\0' + pixels) * 16)
    (DIR / 'ribs.png').write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', data) + chunk(b'IEND', b''))


class Scene:
    def __init__(self):
        self.parts = []
        self.materials = []

    def material(self, name, rgb, roughness=.8, metal=0, emission=None, ribs=False):
        material = dict(name=name, pbrMetallicRoughness=dict(baseColorFactor=[*rgb, 1],
                         metallicFactor=metal, roughnessFactor=roughness))
        if emission:
            material['emissiveFactor'] = emission
        if ribs:
            material['normalTexture'] = dict(index=0)
        self.materials.append(material)
        self.parts.append(([], [], [], [], []))
        return len(self.parts) - 1

    def box(self, mat, at, size, repeat=1):
        p, n, uv, tangent, indices = self.parts[mat]
        for axis in range(3):
            u, v = (axis+1) % 3, (axis+2) % 3
            if axis == 1:
                u, v = v, u
            for sign in (-1, 1):
                start = len(p)
                direction = -sign if axis == 1 else sign
                for a, b in ((-1,-1), (1,-1), (1,1), (-1,1)):
                    position = list(at)
                    position[axis] += sign * size[axis] / 2
                    position[u] += a * direction * size[u] / 2
                    position[v] += b * size[v] / 2
                    p.append(position)
                    n.append(tuple(sign if i == axis else 0 for i in range(3)))
                    tangent.append((*[direction if i == u else 0 for i in range(3)], -1))
                    uv.append(((a+1)*repeat/2, (1-b)/2))
                indices.extend(start+i for i in (0,1,2,2,3,0))

    def sphere(self, mat, at, radius):
        p, n, uv, tangent, indices = self.parts[mat]
        sectors, bands = 64, 32
        for j in range(bands+1):
            t = math.pi*j/bands
            for i in range(sectors+1):
                a = math.tau*i/sectors
                normal = (math.sin(t)*math.cos(a), math.cos(t), math.sin(t)*math.sin(a))
                p.append(tuple(c + radius*d for c, d in zip(at, normal)))
                n.append(normal)
                uv.append((i/sectors, j/bands))
                tangent.append((-math.sin(a), 0, math.cos(a), 1))
                if i < sectors and j < bands:
                    first = j*(sectors+1)+i
                    below = first+sectors+1
                    if j:
                        indices.extend((first, first+1, below))
                    if j < bands-1:
                        indices.extend((below, first+1, below+1))

    def export(self, name, moving=False):
        blob = bytearray()
        views, accessors, primitives = [], [], []

        def store(values, width, dtype, attr):
            at = len(blob)
            fmt = struct.Struct('<'+dtype*width)
            for x in values:
                blob.extend(fmt.pack(*x) if width > 1 else fmt.pack(x))
            views.append(dict(buffer=0, byteOffset=at, byteLength=len(blob)-at))
            blob.extend(bytes(-len(blob) % 4))
            item = dict(bufferView=len(views)-1, componentType=5126 if width>1 else 5123,
                        count=len(values), type='VEC'+str(width) if width>1 else 'SCALAR')
            if attr == 'POSITION':
                item.update(min=list(map(min, zip(*values))), max=list(map(max, zip(*values))))
            accessors.append(item)
            return len(accessors)-1

        model = [f'mesh: "/studio/{name}.gltf"']
        shader = 'moving' if moving else 'opaque'
        for i, (mat, arrays) in enumerate(zip(self.materials, self.parts)):
            attrs = {}
            for key, width, data in zip(('POSITION','NORMAL','TEXCOORD_0','TANGENT'), (3,3,2,4), arrays):
                attrs[key] = store(data, width, 'f', key)
            primitives.append(dict(attributes=attrs, material=i, indices=store(arrays[4],1,'H','')))
            model.extend(['materials {', f'  name: "{mat["name"]}"', f'  material: "/drp/materials/clustered_{shader}.material"'])
            if 'normalTexture' in mat:
                model.append('  textures { sampler: "PbrMaterial_normalTexture" texture: "/studio/ribs.png" }')
            model.append('}')
        doc = dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[0])], nodes=[dict(mesh=0, name=name)],
                   meshes=[dict(primitives=primitives, name=name)], materials=self.materials,
                   accessors=accessors, bufferViews=views, buffers=[dict(uri=name+'.bin',byteLength=len(blob))])
        if not moving:
            doc.update(textures=[dict(source=0)], images=[dict(uri='ribs.png')])
        (DIR/(name+'.gltf')).write_text(json.dumps(doc, indent=2)+'\n')
        (DIR/(name+'.bin')).write_bytes(blob)
        (DIR/(name+'.model')).write_text('\n'.join(model)+'\n')


def generate():
    room = Scene()
    for row, (name, color, metallic) in enumerate(ROWS):
        for col, rough in enumerate(ROUGHNESS):
            mat = room.material(f'{name}_{round(rough*100):02d}', color, rough, metallic)
            room.sphere(mat, center(row, col), RADIUS)

    floor = room.material('Polished', (.23,.25,.28), .11)
    frame = room.material('Charcoal', (.032,.044,.058), .45)
    backing = room.material('Slate', (.15,.19,.23))
    red = room.material('Vermilion', (.76,.075,.025))
    blue = room.material('Cobalt', (.025,.18,.60))
    porcelain = room.material('Trim', (.72,.72,.72), .32)
    panel = room.material('Fluted', (.35,.4,.45), .2, ribs=True)
    strip = room.material('Strip', (0,0,0), emission=(1,.88,.62))
    room.box(floor,(0,-.06,2.95),(9,.12,8.5))
    room.box(backing,(0,2.28,-1.02),(9,4.56,.12))
    for sign, wall in ((-1,red),(1,blue)):
        room.box(wall,(sign*4.44,2.25,.25),(.12,4.5,2.5))
        room.box(wall,(sign*4.44,2.25,4.15),(.12,4.5,1.3))
        room.box(panel,(sign*3.94,2.22,-.86),(.64,4.44,.15),3)
        room.box(frame,(sign*3.51,2.22,-.84),(.15,4.44,.19))
        room.box(strip,(sign*3.51,2.22,-.73),(.032,4.44,.025))
        room.box(porcelain,(sign*2.7,2.25,6.8),(1.2,4.5,.1))
    for row in range(3):
        y = center(row, 2)[1] - RADIUS
        room.box(frame,(0,y-.06,-.18),(6.9,.12,1.48))
        room.box(strip,(0,y-.078,.565),(6.8,.012,.014))
        for col in range(5):
            room.box(porcelain,(center(row,col)[0],y-.018,.56),(.11,.012,.01))
    room.box(frame,(0,4.16,-.19),(7,.15,1.45))
    for z in (1.2,3.8,6.4):
        room.box(frame,(0,4.52,z),(9,.14,.25))
    rib_normal()
    room.export('rack')
    moving = Scene()
    moving.sphere(moving.material('Marker', (.45,.01,.004), .24, emission=(.68,.012,.004)), (0,0,0), .37)
    moving.export('marker', moving=True)


if __name__ == '__main__':
    generate()
