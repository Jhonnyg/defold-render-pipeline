# Moving diffuse receivers

An opt-in [irradiance volume](../../drp/features/gi/README.md#optional-l1-irradiance-volume) example. Gallery spawns 100 matte
spheres. All four modes share a deterministic motion script.
Walls and the arch hide some objects from each camera.

| Key | Mode | Diffuse lighting on actors |
| --- | --- | --- |
| F5 | Eight proxies | The original DRP registry chooses eight. The rest have live direct light and shadows. |
| F6 | Nearest surface | Choose the closest quadrature sample among visible local patch candidates. Copy that patch's incoming indirect and fixed direct terms. |
| F7 | L1 volume | All 100 receive direction-dependent diffuse light. No actor contributes a proxy. |
| F8 | Hybrid | The eight selected actors use the original two-way proxy solver. The other 92 sample the volume. |
| F9 | Pause | Hold sphere positions for a comparison. Press again to resume. |

Use right drag and WASD to inspect the room. Rebuild older Gallery stages
to generate the DGV1 visibility data.

## Build and run

Tested on Apple silicon with the local DRP-enabled Defold engine, Metal, JDK 25,
Bob, Python 3 and Blender 5.3 in background mode. Start with an
[installed Gallery](../../examples/gallery/README.md) with Surface GI enabled.
Set absolute paths for BOB and GALLERY. DMENGINE and VANTAGE_ZIP default to the
installed Gallery copies. PYTHON, BLENDER and CROWD_OUTPUT are optional overrides.

```sh
tools/crowd/run.sh gallery build
tools/crowd/run.sh gallery verify
tools/crowd/run.sh gallery run --config=crowd.mode=3
```

The build copies Gallery into build/crowd/gallery by default, reuses its
installed transfer bake, generates the volume and compiles loose resources
for a prebuilt engine. The source project stays untouched.

The verify action switches through all four modes, asserts the registry occupancy
and checks that all 100 objects have moved before exiting. For matched stills pass
`--config=crowd.still=1`, `--config=crowd.mode=1` through `4`, and the following settings.

| Scene | View | crowd.view | crowd.time |
| --- | --- | --- | --- |
| Gallery | Entrance | 1 | 0 |
| Gallery | Skylight | 3 | 4.5 |

## How the example works

The Gallery grid has 17 × 7 × 23 sites at 0.5 m spacing. Each site has 96
first-hit rays, 26 visibility distances and one nearest patch candidate.
A KD tree maps visible hits to DGI4 sample locations. The GPU projects the
outgoing light into RGB L1 before the filter reuses its storage.

Gallery keeps its baked light groups. The moving models use the three
fixture positions in fixtures.glsl and the uniform sky color in actors.script.
The volume samples each model at its center using per-vertex normals.
Visibility tests suppress blocked neighbors. The volume fades at the grid
edge and falls back to the existing receiver where every site is blocked.

For other scenes, the Blender helper `bake.write_volume` accepts grid bounds
and an optional directional layout independently of the Gallery motion paths.
Use `bake.cast_geometry(src)` with a single untransformed mesh and its matching
transfer bake. With `directional=True`, supply external glTF base color images
and bake the transfer data with zero sky. Each patch stores eight textured
reflectances, a mean reflectance and eight sky visibility records from
16 cosine-weighted rays each.
