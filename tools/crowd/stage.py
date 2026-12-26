"""Assemble a disposable Gallery project outside the source tree. Use an existing DRP-enabled engine."""
from pathlib import Path
import argparse, shutil, zipfile

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[1]
def change(path, old, new):
    s=path.read_text()
    assert old in s, (path,old)
    path.write_text(s.replace(old,new))

def stage(dest,gallery,vantage,giz):
    gi=dest/'drp/features/gi'
    crowd=dest/'crowd'
    crowd.mkdir(parents=True,exist_ok=True)
    (dest/'game.project').write_text('\n'.join(l for l in (gallery/'game.project').read_text().splitlines()
        if not l.startswith(('dependencies#','custom_resources','gi_path ','gi_source ')))+'\n')
    for folder in ('gallery','input'):
        shutil.copytree(gallery/folder,dest/folder,dirs_exist_ok=True)
    for folder in ('debug','features','internal','materials','profiles','shaders'):
        shutil.copytree(ROOT/'drp'/folder,dest/'drp'/folder,dirs_exist_ok=True)
    for p in (ROOT/'drp').glob('*.*'):
        if p.suffix in ('.lua','.render','.render_script'):shutil.copy2(p,dest/'drp')
    with zipfile.ZipFile(vantage) as z:
        for name in z.namelist():
            rel=name.partition('/')[2]
            if rel.startswith('vantage/') and not name.endswith('/') and '..' not in Path(rel).parts:
                p=dest/rel
                p.parent.mkdir(parents=True,exist_ok=True)
                p.write_bytes(z.read(name))
    shutil.copy2(HERE/'actors.script',crowd/'actors.script')
    shutil.copy2(gallery/'gallery/matte_sphere.glb',crowd/'orb.glb')
    shutil.copy2(giz,crowd/'scene.giz')
    (crowd/'orb.model').write_text('mesh: "/crowd/orb.glb"\nmaterials { name: "matte" material: "/crowd/orb.material" }\n')
    (crowd/'orb.material').write_text((gi/'diffuse_model.material').read_text().replace('tags: "drp_gi_diffuse_model"','tags: "model"').replace('name: "drp_gi_diffuse_model"','name: "orb"'))
    (crowd/'orb.go').write_text('components { id: "model" component: "/crowd/orb.model" }\n')
    (crowd/'orb.factory').write_text('prototype: "/crowd/orb.go"\n')
    (crowd/'actors.go').write_text('components { id: "actors" component: "/crowd/actors.script" }\ncomponents { id: "orb" component: "/crowd/orb.factory" }\n')
    project=dest/'game.project'
    change(project,'[project]','[project]\ncustom_resources = /crowd/scene.giz,/crowd/visibility.bin')
    change(project,'[drp]','[drp]\ngi_path = /crowd/scene.giz\ngi_volume_models = 1\ngi_volume_path = /crowd/visibility.bin')
    with project.open('a') as f:
        f.write('\n[crowd]\nmode = 4\nstill = 0\ntime = 0\n')
    shutil.copy2(HERE/'fixtures.glsl',crowd/'fixtures.glsl')
    change(gi/'volume_model.vp','#define GI_VOLUME_MODEL','#define GI_VOLUME_MODEL\n#define GI_VOLUME_FIXTURES')
    with (gi/'volume_model.vp').open('a') as f:
        f.write('#ifndef EDITOR\n#include "/crowd/fixtures.glsl"\n#endif\n')
    scene_file=dest/'gallery/gallery_gi/main.collection'
    buttons=dest/'input/game.input_binding'
    scene_file.write_text(scene_file.read_text().split('embedded_instances {\n  id: "receiver"')[0])
    (dest/'gallery/lighting.script').write_text('-- The crowd controller owns the proxy registry in this experiment.\n')
    change(dest/'gallery/views.script','set_view(self, self.views[1])','''set_view(self, self.views[sys.get_config_number("crowd.view",1)])''')
    change(dest/'gallery/views.script','{ position = go.get_position(), rotation = go.get_rotation() }','view(0,2.55,5.50,0,-0.23)')
    (dest/'gallery/controls.gui_script').write_text('function init(self) msg.post("/camera","acquire_input_focus") end\n')
    with scene_file.open('a') as f:
        f.write('\ninstances { id: "crowd" prototype: "/crowd/actors.go" }\n')
    with buttons.open('a') as f:
        for i in range(1,5):
            f.write('\nkey_trigger { input: KEY_F%d action: "crowd_%d" }\n'%(4+i,i))
        f.write('key_trigger { input: KEY_F9 action: "crowd_pause" }\n')

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    for k in ('dest','gallery','vantage','giz'):
        parser.add_argument('--'+k,type=Path,required=True)
    args=parser.parse_args()
    if args.dest.resolve() in (args.gallery.resolve(),ROOT):
        parser.error('Choose a separate output directory')
    if args.dest.exists() and any(p.name not in ('crowd','.crowd-stage') for p in args.dest.iterdir()) and not (args.dest/'.crowd-stage').exists():
        parser.error('Use an empty output directory or an existing crowd stage')
    args.dest.mkdir(exist_ok=True,parents=True)
    (args.dest/'.crowd-stage').touch()
    stage(**vars(args))
