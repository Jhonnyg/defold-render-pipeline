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

`dof_spec.lua` checks both presets, lens controls, camera and sampler limits,
debug views and target lifetime. It verifies that auto exposure meters the
sharp scene and bloom reads the blurred result. `hdr_spec.lua` checks depth
texture allocation and fallback. For a GPU check, use the [DoF controls](../drp/debug/README.md#live-controls)
to shift focus between near and far objects. Inspect silhouettes in the
**Near bokeh** and **Far bokeh** views, then press **F4** to check the scene.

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
and the other five rigid receiver materials are ready to use in the editor.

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
