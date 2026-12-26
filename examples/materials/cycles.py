"""Blender reference for the material studio. Writes linear, ungraded passes."""
import argparse
import math
from pathlib import Path
import sys

import bpy
from mathutils import Quaternion, Vector

sys.path.insert(0, str(Path(__file__).parent))
from generate import DIR, EYE, PITCH, DETAIL_EYE, DETAIL_PITCH, FOV, SKY, ROWS, ROUGHNESS

parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
parser.add_argument("--width", type=int, default=1920)
parser.add_argument("--samples", type=int, default=128)
parser.add_argument("--marker", action='store_true')
args = parser.parse_args(sys.argv[sys.argv.index('--')+1:])

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
basis = Quaternion((1, 0, 0), math.pi/2)
bpy.ops.import_scene.gltf(filepath=str(DIR/'rack.gltf'), import_shading='NORMALS', merge_vertices=False)
if args.marker:
    bpy.ops.import_scene.gltf(filepath=str(DIR/'marker.gltf'), import_shading='NORMALS', merge_vertices=False)
    bpy.context.selected_objects[0].location = basis @ Vector((0, .92, 1.67))

# Keep the renderer comparison to a single glossy event. The reference
# still uses the real base color, metallic factor and normal map of the glTF.
for row, (name, color, metal) in enumerate(ROWS):
    for col, rough in enumerate(ROUGHNESS):
        mat = bpy.data.materials[f'{name}_{round(rough*100):02d}']
        mat.pass_index = 1 + row*5 + col
        shader = next(n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
        assert abs(shader.inputs['Roughness'].default_value-rough) < 1e-5
        assert shader.inputs['Metallic'].default_value == metal
        assert all(abs(a-b)<1e-5 for a,b in zip(color,shader.inputs['Base Color'].default_value))
        shader.distribution = 'GGX'
for idx, name in enumerate(('Polished','Fluted','Marker'), 16):
    if name in bpy.data.materials:
        bpy.data.materials[name].pass_index = idx

cam = sc.camera = bpy.data.objects.new('Camera', bpy.data.cameras.new('Camera'))
sc.collection.objects.link(cam)
cam.data.sensor_fit = 'VERTICAL'
cam.data.lens = cam.data.sensor_height / (2 * math.tan(FOV/2))
cam.data.clip_start, cam.data.clip_end = .1, 40
cam.location = basis @ Vector(DETAIL_EYE if args.marker else EYE)
cam.rotation_mode = 'QUATERNION'
cam.rotation_quaternion = basis @ Quaternion((1,0,0), DETAIL_PITCH if args.marker else PITCH)
sc.world = bpy.data.worlds.new("Sky")
if not sc.world.use_nodes:
    sc.world.use_nodes = True
sc.world.node_tree.nodes.get('Background').inputs['Color'].default_value = (*SKY, 1)
sc.render.engine = 'CYCLES'
sc.cycles.device = 'CPU'
sc.cycles.samples = args.samples
sc.cycles.seed = 17
sc.cycles.use_denoising = sc.cycles.use_adaptive_sampling = False
sc.cycles.glossy_bounces = 1
sc.cycles.max_bounces = 9
sc.cycles.diffuse_bounces = 8
sc.cycles.pixel_filter_type = 'BOX'
sc.cycles.blur_glossy = 0
sc.render.resolution_x = args.width
sc.render.resolution_y = args.width * 9 // 16
sc.render.resolution_percentage = 100
sc.render.use_compositing = False
view = sc.view_layers[0]
view.use_pass_material_index = True
view.use_pass_glossy_direct = view.use_pass_glossy_indirect = view.use_pass_glossy_color = True
sc.render.image_settings.media_type = 'MULTI_LAYER_IMAGE'
sc.render.image_settings.file_format = 'OPEN_EXR_MULTILAYER'
sc.render.image_settings.use_exr_interleave = True
sc.render.image_settings.color_depth = '32'
sc.render.image_settings.exr_codec = 'ZIP'
sc.render.filepath = str(args.output.resolve())
bpy.ops.render.render(write_still=True)
