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
c++ -std=c++11 -O2 tests/taa_math_spec.cpp -o /tmp/drp-taa-math-spec
/tmp/drp-taa-math-spec
c++ -std=c++11 -O2 tests/shadow_math_spec.cpp -o /tmp/drp-shadow-math-spec
/tmp/drp-shadow-math-spec
```

The shadow suites cover complete point-light allocations, cascade fitting,
cache invalidation, point filter budgets, cube-face overlap, contact ray
steps, shared depth and AO fallback, GPU buffer offsets and filter math.
The clustered suite checks PCSS depth priming with and without contact
shadows, write masks, skinned and masked geometry and the Surface GI bypass.
For a visual check, open [Shadows](../examples/shadows/README.md), press
**5** and compare **2** with **3**. The raised sphere should have a wider
penumbra under PCSS. Press **8** and **Space** to check all three lights
on a moving caster. Press **7** for point PCSS, **T** to compare contact
budgets and **L** for the 64-view stress case. Inspect the directional,
local and contact views under **F1**. Press **R**, then **M** to exercise
a partially cached local atlas with two moving lights. See the [Sponza
checks](../docs/SHADOW_PROFILING.md#sponza) for animated characters and
alpha-tested foliage.

`motion_blur_spec.lua` checks camera-only blur with AA excluded, the shared
model pass, optional transparent draw, TAA jitter, camera cuts, control changes, sampler and depth limits,
allocation failures, debug views and cleanup. `graph_effects_spec.lua` checks
pass ordering, plan reuse and independent toggles. For a GPU check, use the
[Bridge motion preset](../examples/antialiasing/README.md#motion-blur).
Pause camera and plane movement and compare blur on and off with **B**.
With the motion-vector engine, start just the plane and compare **V** on
and off with AA disabled. Only the moving plane and its trail should change.
Use [Crossing planes and glass](../examples/antialiasing/README.md#crossing-planes-and-glass)
for the two-axis case. Compare the same crossing after **R** with each
**G** setting. Check that the glass edges blur when moving, the cables
remain visible through the tint and the horizontal trail continues past
the vertical plane.

`dof_spec.lua` checks both presets, lens controls, camera and sampler limits,
debug views, live tier changes, temporal history allocation, invalidation,
reprojection bindings, the skinned motion pass with TAA off, exclusion of
blended surfaces from that pass, quarter-resolution blur axes, target
reuse, the 10- and 20-pixel pyramid thresholds and foreground pass removal.
It verifies that auto exposure meters the sharp scene and bloom reads the
blurred result. `hdr_spec.lua` checks depth
texture allocation and fallback. For a GPU check, use the [DoF controls](../drp/debug/README.md#live-controls)
to shift focus between near and far objects. Inspect silhouettes in the
**Near bokeh** and **Far bokeh** views, then press **F4** to check the scene.
The HDR math test runs the DoF history filter on moving highlights, dark
edges and fast motion. In the [DoF example](../examples/post_effects/README.md#depth-of-field),
press **R**, **9**, then **M** to check moving occluders. Press **M** again
to test a moving reflection with the camera and geometry still. See the
[skinned animation and glass checks](../docs/DOF_PROFILING.md#skinned-animation-and-glass)
for the GPU comparisons, including a DoF-off control for TAA.

`film_spec.lua` checks both presets, grouped controls, grain timing and HDR
fallback. It verifies that all four presentation shaders reuse their existing
samplers, draws and targets. The HDR math test checks vignette edges, grain
distribution and frame-to-frame variation, and dither on a smooth gradient.
In the [film example](../examples/post_effects/README.md#film-effects), use
**3** as a baseline, then **4**, **5** and **6** to isolate each effect.
Inspect dithering at native resolution. Press **R** to restore all three.

`grading_spec.lua` checks grouped controls, neutral bypass, texture lifetime,
fallback and the HDR draw with different combinations of exposure and bloom.
The HDR math test checks the production grading functions and LUT sampling
coordinates. Use the [grading presets](../examples/post_effects/README.md#color-grading)
to compare no LUT with Identity, then inspect both stylized LUTs and adjust
the two strength controls. With no LUT and saturation at zero, the scene
should be grayscale while the GUI retains its colors.

`exposure_spec.lua` checks metering, history, camera cuts, control changes,
allocation failures and presentation with and without bloom. The HDR math
test exercises the production luminance, EV and adaptation functions.
For a GPU check, use the [Helios lighting cycle](../examples/post_effects/README.md#automatic-exposure).
Press **3** and **4** to compare manual and automatic response. In the
Exposure adaptation view the cyan marker should follow the amber target.

`bloom_spec.lua` checks the feature through the real frame dispatcher, including
runtime edits, odd dimensions, pooled targets, HDR fallback and debug views.
The HDR math test also runs the GLSL soft threshold over a range of highlights.
For a GPU check, use the [Helios scene](../examples/post_effects/README.md).
Compare **1** with **2**, then alternate between Low and High in the Bloom tab.
Turn off HDR and verify that the scene stays visible and bloom reports why it
is unavailable. Re-enable HDR, then inspect Bloom highlights and Bloom glow.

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
The texture tests also check sampler selection, reset, rollback on failure,
compatibility mode and the absence of sampler writes on unchanged frames.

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

## DX12 cached GI

On Windows, build Gallery with Bob's `--debug-output-hlsl true` option.
Use a Visual Studio x64 developer prompt at the DRP root. Set `GALLERY` to
the example's project directory.

```bat
cl /nologo /EHsc /std:c++17 /O2 tests\denoise_reuse_dx12.cpp d3d12.lib dxgi.lib
denoise_reuse_dx12.exe "%GALLERY%\build\default\drp\features\gi\denoise.spc"
```

The test replays the compiled shader on DXGI adapter 0. Append an adapter
index to select another GPU. Use real hardware. WARP passed even with the
original bug on the RTX 3060 Ti (driver 610.88).

All four cases should report `wrong 0` and the process should exit with 0.
Only stride 2 with reuse off should change the 64 scratch entries. Stride 4
must resolve lighting and mark history valid even on a cached frame.
If the shader's buffer bindings or record layout change, update this fixture
alongside `denoise.cp`, `active.glsl` and `graph.glsl`.

The AA suite covers project settings, runtime resets, missing dependencies,
device limits, HDR and LDR ordering, custom outputs, both presets, debug source
lifetime, resize, allocation failures and cleanup.

TAA checks cover centered jitter, swapping history targets, HDR resolve order,
LDR presentation, sampler limits, camera cuts, skipped frames, motion draw
order, previous camera transforms, vector target lifetime and camera-only
fallback. The math test runs the GLSL depth selection and rejection functions
on synthetic patches, including equal depths and a stationary disocclusion.
With the motion-enabled engine, press **6**, **M**, then **8**. Compare **9**
for a one-pixel expansion. Repeat on **7** to include the diagonals.
Verify that only the plane moves, **M** freezes it and clears velocity, and
**V** toggles the extra target. Return to **6** or **7**. Pan with **Space**,
reset with **R**, then switch to **1** (Off) and **2** (SMAA). Check that
the camera stops jittering when leaving TAA and that the GUI stays sharp.

### Checking built mipmaps

In a disposable copy of the [bridge project](../examples/antialiasing/README.md)
with DRP installed, point `SPEC` to the absolute path of `tests/TextureProfilesSpec.java`.
Use the same Bob jar for the regression check and both uncompressed builds.
The second preset requires the [engine mip filters](https://github.com/defold/defold/issues/14164).

```sh
java -cp "$BOB" "$SPEC" --fixtures
java -jar "$BOB" --settings filtering.settings --settings fixtures.settings resolve build
java -cp "$BOB" "$SPEC" build/default
java -jar "$BOB" --settings surfaces.settings --settings fixtures.settings --output build/surfaces build
java -cp "$BOB" "$SPEC" build/surfaces build/default
```

The test checks the complete mip chains for a cutout, a normal map and a
control texture. It compares level zero, normal lengths and alpha coverage.

### Optional SMAA pixel tests

With ModernGL installed in a Python environment and an OpenGL 3.3 context
available, run `python3 tests/aa_shader_spec.py -v`. The test compiles the
three fragment shaders with the bundled fullscreen vertex shader and uses
the actual packed lookup data. It checks flat colors, aligned edges,
thresholds, diagonal and shallow lines, linear-light blending and alpha.
ModernGL is only needed for this test.

For engine integration, run the [bridge scene](../examples/antialiasing/README.md)
in both clustered and compatibility builds. Compare **1**, **2** and **3**
at the same pose, inspect **4** and **5**, then pan and reset. The stationary
image should return and the HUD should stay crisp in every view.

## Gallery package

On Apple silicon, set the paths in the [Gallery guide](../examples/gallery/README.md)
and run `./tests/gallery_smoke.sh`. Use absolute environment paths because
the test works in a temporary directory. It uses tracked files from the
checkout, resolves three local archives, checks the bake after a light edit,
bundles with the supplied engine and verifies that restore and a subsequent
build return to the source scene. It also exports a temporary compatibility
project and checks both of Bob’s bundle graphs. The GI build must include
the diffuse and reflection bakes and the lighting programs. The compatibility build must start with
the source lights and omit compute programs, GI materials and the bake.
The test leaves the working project untouched.

The same test builds Gallery's WebGPU shaders locally. It checks the
compute programs and the fragment input limit for GI receivers. A browser
run is still needed to verify pipeline creation, buffer bindings and the
rendered image. Use a WebGPU engine with the DRP native extension linked
in and confirm the startup log reports `ADAPTER_FAMILY_WEBGPU`.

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

In [Gallery](../examples/gallery/README.md#compare-reflections), switch between
Standard, High and Ultra in **F1 → Surface GI**. With **Reflections** on
**Auto**, check the effective bounce count and method in the footer. Press
**H** to compare Off, Probes and Hybrid. Restore the feature to return to
the project's choices.

Check the [GI memory targets](../docs/GI_MEMORY.md) in the footer and
the render script. Compare the same camera at different resolutions.
Turning off reflections should release the atlas and both kinds of
screen targets. The uploaded graph and probe buffers stay resident.
Disable reflection baking and rebake to test the diffuse-only package.

Move a ball in front of the polished floor. The static box probes should
stay stable while the camera turns. Hybrid should show the visible ball.
Ultra should reduce its trail over the background. Move the ball out of
view and check both the probe fallback and the transition at the screen
edge. Use [Material Studio](../examples/materials/README.md) to check
the transition from polished to rough materials and moving highlights.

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
**Object bounce** with the sphere near the floor. Look for a small local
change. Check that the distant walls retain their original color.
