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
```

When changing the renderer list or GI receivers, edit `drp/drp.render`
(one resource per line) and `drp/features/gi/opaque.material` (one cluster
constant per line). Run `python3 tools/generate_render_resources.py` and
check in the results. Only maintainers need this step. The smaller renderers
and the other five rigid receiver materials are ready to use in the editor.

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

From the project root, use the same Bob jar to build Sponza and inspect the
compiled texture profiles and every source PNG's mip chain through 1×1.
The second command uses Java source-file mode and expects a loose build.

```sh
java -jar "$BOB" --settings examples/sponza/filtering.settings resolve build
java -cp "$BOB" tests/TextureProfilesSpec.java build/default
```

With [Bob from the mipmap branch](../drp/features/textures/README.md#foliage-and-normal-maps),
compare the combined SMAA and surface preset to the standard build above.
Use each settings file on its own. The check reads `game.projectc` to verify
SMAA High, 4× filtering and the selected profile in the compiled project.

```sh
java -jar "$BOB" --settings examples/sponza/surfaces.settings --output build/surfaces build
java -cp "$BOB" tests/TextureProfilesSpec.java build/surfaces build/default
```

Defold's texture generator tests cover normal cancellation, straight and
premultiplied alpha, cutoff handling and authored KTX2 levels. This check reads
the compiled model bindings, compares all original base levels and untouched
textures, checks every generated normal against RGB8 quantization error and
measures the three cutouts both at texel centers and between texels. Bilinear
coverage must stay within one percentage point down to 2×2 on these assets.
Use uncompressed builds for the byte and direction checks.

For a GPU check, hold the camera steady, hide the overlay and capture the
same view at 4×, bilinear, trilinear, 2×, 4×, 8×, 16×, material and 4×.
In Sponza, bilinear and material should match. Compare repeated 4× frames
within a run to catch stale sampler state. On the Mac test machine, these
matched byte for byte on both Metal and Vulkan with Forward+ and compatibility
rendering. Allow small differences between launches. Separate 1080p Metal
captures of the interactive example differed at up to 19 pixels.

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
the bake and the gather program. The compatibility build must start with
the source lights and omit compute programs, GI materials and the bake.
The test leaves the working project untouched.

See the [six-scene Surface GI results](../docs/GI_VALIDATION.md) for the
Metal configuration, performance measurements and remaining limitations.
