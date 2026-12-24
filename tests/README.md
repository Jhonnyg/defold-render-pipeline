# Regression checks

Run from the project root with LuaJIT (or a compatible Lua runtime), Python 3,
and a C++11 compiler:

```sh
luajit tests/run.lua
luajit tests/gi_package_spec.lua
luajit tests/gi_registry_spec.lua
luajit tests/gi_character_spec.lua
luajit tests/cornell_spec.lua
python3 tools/generate_render_resources.py --check
python3 tests/compatibility_spec.py
c++ -std=c++11 -O2 tests/cluster_geometry_spec.cpp -o /tmp/drp-geometry-spec
/tmp/drp-geometry-spec
c++ -std=c++11 -O2 tests/hdr_math_spec.cpp -o /tmp/drp-hdr-math-spec
/tmp/drp-hdr-math-spec
```

When changing the renderer list or GI receivers, edit `drp/drp.render`
(one resource per line) and `drp/features/gi/opaque.material` (one cluster
constant per line). Run `python3 tools/generate_render_resources.py` and
check in the results. Only maintainers need this step. The smaller renderers
and the generated receiver materials are ready to use in the editor.
The generator also makes the dedicated probe shaders from the adaptive
receiver programs and the skinned vertex program. Run it after changing
those shader entry points or their materials.

The Lua tests exercise quality selection, required device-limit boundaries,
4K dispatches, projection changes, compatibility exports, allocation sizing,
and resize/profile transitions with mocked rendering and native APIs.

The GI package checks use synthetic DGI4 blocks for malformed offsets,
prebound and hashed vertex lookups, multi-block uploads and cleanup after
failed allocations. Volume cases cover both DGV1 layouts, invalid grid axes,
stale bake tags, invalid nearest and ray indices, and device limits. They distinguish usable edge hints from legacy records.
The clustered tests exercise GI dispatch, fixed light gains, proxy uploads,
adaptive material selection and fallback, startup debug views, optional GUI
ordering, shadow target cleanup and the forward fallback.
The registry and character tests cover removal, priority, budget transitions,
bone transforms and level of detail. Use a real native
bake for a separate engine check of zlib decoding and shader output.

The C++ fixture includes the actual GLSL geometry helpers through a small
vector adapter. It checks the spotlight false-negative regression, 20,000
boxes containing known illuminated points, and perspective/orthographic ray
reconstruction. It does not maintain a second copy of the culling algorithm.

The Python checks export an isolated project, verify that the source and scene
files are preserved, and traverse the exported renderer/material shader
references to ensure compute and SSBO resources are unreachable.

These tests do not execute GPU work. Before release, build both shader paths
and run backend smoke scenes for synchronization, shading, alpha coverage,
overflow, transparency, and camera movement. Orthographic cameras with positive
near/far depths use clustering; cameras whose clip range crosses the eye use
conventional shading for that frame.

HDR coverage includes scene/resolve ordering, linear output for each PBR
surface pass, presenter lifetime, target reuse and resize, runtime exposure,
profile/capability fallback, allocation failures, and texture unbinding. The
HDR C++ fixture compiles the actual GLSL tone curve and transfer function,
including highlight values above 1 and the maximum half-float scene value.

## Gallery package

On Apple silicon, set the paths in the [Gallery guide](../examples/gallery/README.md)
and run `./tests/gallery_smoke.sh`. Use absolute environment paths because
the test works in a temporary directory. It uses tracked files from the
checkout, resolves three local archives, checks the bake after a light edit,
bundles with the supplied engine and verifies that restore and a subsequent
build return to the source scene. It also exports a temporary compatibility
project and checks both of Bob’s bundle graphs. The GI build must include
the bake and the gather program. The compatibility build must start with
the source lights and omit compute programs, GI materials and the bake.
The test leaves the working project untouched.

See the [six-scene Surface GI results](../docs/GI_VALIDATION.md) for the
Metal configuration, performance measurements and remaining limitations.

Verify the reflection probe search with a synthetic floor, a partition
and an open sky. The same test checks emitter visibility, apparent area,
sRGB texture decoding, a tiny textured source, packed HDR colors and
depth moments on a plane, including edge texels and sky misses. It
checks the optional capture fit against a glossy floor, a matte surface,
a separate influence region and an obstruction between visible targets.
It only needs Blender's bundled Python modules.

```sh
blender -b --factory-startup --disable-autoexec --python-exit-code 1 --python tests/reflection_probe_spec.py
```

In the [relit Gallery](../examples/gallery/README.md#relight-the-boxes-as-the-sun-moves),
compare the rough wall and polished floor with `drp.gi_probe_local` on and
off. Inspect the specular view with **Z**. The box modes should keep the
sky visible in both settings. The cube modes should be unchanged.

Gallery has no static emitters. Changing **Reflected emission** should
leave it unchanged. With a static glowing mesh and an RPL3 bake, compare
the same view at gains 0 and 1. Only the reflection of the glowing mesh
should change. Check rough surfaces with the local blend enabled too.

For RPL4 and RPL5 compare **Probe depth mode** 0 through 3 at the same camera.
Mode 0 should match a bake without depth. Check that the floor under
the Gallery bench stays visible in mode 2, especially across probe overlaps.
In mode 3, use **6** for selective probes and **X** to add half-resolution
SSR. Press **Z** to isolate reflections. The red ball should reflect in the
polished floor while visible in **X**. Look away from the ball and check
that the room reflection remains. Use **O** for the older hybrid with links.

For polished probes, bake once with `--polished-side 32` and once with
`--polished-side 32 --fit-eyes`. Keep the camera and lighting fixed. In
the specular view, check the floor at grazing angles and the reflections
of windows near the room corners. Compare the same file with and without
`drp.gi_probe_atlas=0` to exercise both sampling paths.

With RPL5, remove all registered actors and face away from all glossy
surfaces. In mode 9, `half_ssr_bytes` should fall to zero, with the local
probe reflection still active. Turn back and verify the screen trace
returns. Repeat with `drp.gi_ssr_culling=0` to keep the targets allocated.

Repeat mode 9 with `drp.gi_probe_depth=3` and `drp.gi_rough_resolution`
set to `half`, `quarter` and `adaptive`. Compare the half setting to the legacy
`drp.gi_half_rough=1` launch. Include adjacent 0.60 and 0.90 rough surfaces
to exercise both sampling rates and inspect the join while panning.
Check the floor reflection of a moving ball, thin edges around the bench
and lamp brightness across overlapping probes. Resize to an odd viewport
and verify the last column and row. With glossy receivers visible,
`rough_resolution` should match the setting with unchanged `half_ssr_bytes`. A matte-only
view should switch to `atlas_only` with zero screen bytes. Depth mode 2
should return to the original shaders.

For a polished RPL7 bake, check mode 9 at roughness 0.04, 0.08, 0.20
and 0.42. Pan across a window reflection and watch the edges of a moving
ball. The filter changes its sample count as the projected width changes.
Look for sudden jumps in brightness or shape. Switch to mode 5 to isolate
the probes. Inspect grazing reflections on uneven ground and check that
open sky and face-on highlights remain visible. Use the same probe file,
camera and sun for each comparison.

With mode 9, depth mode 3 and the selection grid off, use a matte
view with overlapping boxes and a nearby glowing mesh. Compare
`gi.specular` at `drp.gi_roughness` values 0.839, 0.84, 0.841 and 1.
Check for a brightness step at 0.84 and verify that moving closer
to the lamp still changes the reflection. Repeat with
`drp.gi_probe_emission=0` and with a probe file without emitters.
Check that receivers outside all boxes get no probe light.

Compare the half setting with `drp.gi_probe_selection=0` and `1`. Pan
across a probe boundary and repeat with the glossy receivers out of view.
Check `selection_cells` and the 131,088-byte increase in `buffer_bytes`.
Then launch without a probe file and with `drp.gi_specular=0`. Toggle
reflections on, off and back on. Check `diffuse_only` on surface receivers
and verify the first toggle adds exactly 32 bytes per patch, once.

Check `drp.gi_updates=auto` against `always` in the same four-bounce pan.
Keep camera-dependent reflections active. Repeat with a moving emitter,
a rotating native spot and a sun sweep without sending `gi_probe_dirty`.
Stop the sun to check patch history convergence. Compare matching frames
and use GPU timings for the gathers. Both modes submit all four dispatches.
`update_reason` reports CPU eligibility only.

Run the same pan with `drp.gi_probe_updates=dirty` and `drp.gi_updates=always`. After the first
frame, expect zero `probes_refreshed` while the lights and proxies stay
fixed. Check that the floor reflection moves with the camera. Test a
moving emitter and notify the renderer for each sun change. With
`staggered` and continuous motion, verify that the final half updates
once when motion stops. Switch to direct lighting and back to force
a complete refresh.

For the actor regression, turn off **Emissive bounce** and toggle
**Moving object bounce** with the sphere near the floor. A small local
change is expected. A saturated red wash across distant walls means the
proxy may be normalizing its direct light with the packed center channel.
Repeat in the link mode with **Baked directions** off to exercise that packing.
