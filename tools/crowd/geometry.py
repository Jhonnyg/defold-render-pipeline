"""Read a single untransformed glTF mesh for volume visibility and reflectance."""
from pathlib import Path
import base64, json, struct
import numpy as np

def geometry(src, surfaces=False):
    src = Path(src)
    if src.suffix == '.glb':
        blob = src.read_bytes()
        length, = struct.unpack_from('<I', blob, 12)
        doc = json.loads(blob[20:20+length])
        binary = blob[28+length:]
    else:
        doc = json.loads(src.read_text())
        binary = base64.b64decode(doc['buffers'][0]['uri'].split(',')[1])
    assert len(doc['nodes']) == 1 and set(doc['nodes'][0]) <= {'mesh', 'name'}
    def read(index):
        a = doc['accessors'][index]
        view = doc['bufferViews'][a['bufferView']]
        cols = {'SCALAR':1,'VEC2':2,'VEC3':3}[a['type']]
        dtype = np.dtype({5126:'<f4',5125:'<u4',5123:'<u2',5121:'u1'}[a['componentType']])
        return np.ndarray((a['count'],cols), dtype, binary, view.get('byteOffset',0)+a.get('byteOffset',0),
                          strides=(view.get('byteStride',cols*dtype.itemsize),dtype.itemsize))
    for p in doc['meshes'][0]['primitives']:
        material = doc['materials'][p['material']]
        name = material.get('name', '')
        verts = read(p['attributes']['POSITION'])
        indices = read(p['indices']).reshape(-1,3) if 'indices' in p else np.arange(len(verts)).reshape(-1,3)
        faces = indices.astype(np.int32)
        if surfaces:
            mat = material.get('pbrMetallicRoughness', {})
            rgb = np.asarray(mat.get('baseColorFactor',[1]*4)[:3])*(1-mat.get('metallicFactor',1))
            texture = mat.get('baseColorTexture')
            image, uv = None, None
            if texture:
                source = doc['images'][doc['textures'][texture['index']]['source']]
                uri = source.get('uri', '')
                if not uri or uri.startswith('data:'):
                    raise ValueError('Directional baking needs external base color images')
                image = src.parent/uri
                uv = read(p['attributes']['TEXCOORD_%d' % texture.get('texCoord', 0)])
            yield verts, faces, uv, rgb, image
        else:
            yield name, verts, faces
