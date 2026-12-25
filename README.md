# Defold Render Pipeline

Defold Render Pipeline (DRP) brings Forward+ clustered lighting, glTF PBR
materials, ambient occlusion, HDR tone mapping, depth of field, bloom, color grading, film effects
and one-bounce diffuse global illumination to Defold. Surface GI combines a static surface bake
with live lighting, shadows and moving objects.

## Try Surface GI

Download the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/DRP-Cornell.zip)
or [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/DRP-Gallery.zip).
Extract the project, open its `game.project`, fetch libraries and reopen it.
Right-click the `.surfacegi` file, choose **Bake and Enable Surface GI in DRP**,
then build. Surface GI needs compute shaders, storage buffers, float targets
and an engine built with the DRP native extension. We tested on Apple silicon
with Metal and on Windows with DirectX 12, Vulkan and OpenGL 4.3.
For desktop OpenGL, set `opengl_version_hint = 43` in the `[graphics]` section
of `game.project`. Both examples already request this version.

For your own project, copy the [DRP 0.1.1 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/defold-render-pipeline-0.1.1.zip)
and [Lightbaker 0.2.1 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.2.1/defold-lightbaker-0.2.1.zip)
links into **Project → Dependencies**. Choose **Project → Fetch Libraries**
and reopen the project. Follow the [collection setup guide](drp/features/gi/README.md).

If you copied a custom render file from RC1, follow the
[resource migration instructions](drp/features/gi/README.md#connect-a-collection)
before building. Projects using the stock DRP renderer need no manifest edits.

## Library packaging

The reusable library lives in `drp/`. Its `ext.manifest` and `src/` directory
provide the native extension alongside the Lua modules, render resources,
materials, shaders, and features. The repository's `game.project` exports this
single directory. The top-level files are the public Lua API (`drp.lua`), the
render script, the clustered and compatibility `.render` entry points, and the
extension manifest. Supporting Lua modules live in `drp/internal/`; applications
continue to use `require("drp.drp")`.

The library export setting is:

```ini
[library]
include_dirs = drp
```

Examples, tests, and development tools stay outside the library. Existing
`require("drp.drp")` imports and `/drp/` resource paths also work when DRP is
loaded as a project dependency.

Consuming projects must use an engine/editor/Bob build containing the modular
`/builtins/materials/gltf_*.glsl` shaders and apply the
[project configuration](#project-configuration) below. DRP uses those built-in
glTF shaders directly; no asset-pbr dependency is needed. Defold does not inherit
a library's project settings. Vantage is only needed for this repository's examples.
See [shader integration](drp/shaders/README.md) for the engine/DRP boundary and
material behavior when upgrading.

## Current API

```lua
local drp = require("drp.drp")

local state, err = drp.initialize({
    quality = "medium",
})

assert(state, err)

-- Requests are validated immediately and activated by begin_frame().
local request, request_err = drp.set_quality("high")
assert(request, request_err)

local transition = drp.begin_frame(1 / 60)
print(drp.get_requested_quality())
print(drp.get_effective_quality())
```

The bundled `/drp/drp.render` calls `drp.begin_frame()` at the start of each
frame. Applications should normally not call it themselves when using that
render script.

## Built-in profiles

- `low`: portable conventional-forward baseline.
- `medium`: default Forward+ target.
- `high`: higher light, shadow, and post-processing budgets.
- `ultra`: experimental maximum-quality target.

The `medium`, `high`, and `ultra` profiles activate clustered lighting. On a
cluster-capable device, switching to `low` uses conventional glTF
material overrides for the same scene. These profiles also enable HDR scene
rendering and tone mapping automatically when using `/drp/drp.render`; no HDR
game object is required. They also enable screen-space ambient occlusion with
depth-aware filtering. Low defaults to LDR with AO off. Depth of field is
opt-in on every profile. Shadow quality and temporal settings still describe
future rendering intent.
See [HDR setup and controls](drp/features/hdr/README.md) and
[GTAO setup and controls](drp/features/gtao/README.md).

For baked collections, [surface GI](drp/features/gi/README.md) adds
diffuse bounce, adjustable fixed lights and shadow maps for the first live
sun and spotlight. Moving models and animated characters can share eight
spherical proxies for bounce and occlusion. Lightbaker's generated settings
activate GI. Start with the [Cornell box](examples/cornell/README.md) to
adjust one lamp and isolate its bounce. In the [standalone Gallery](examples/gallery/README.md)
you can rotate the sun and launch moving objects with the local DRP engine.

Devices without compute/SSBO support need a **compatibility build**: Defold loads
render and model shader resources before the Lua quality fallback can run.
Generate a separate source tree that preserves scene and material paths:

```sh
python3 tools/prepare_compatibility.py --output /tmp/drp-compatibility
```

Build that directory with Bob or open it in Defold. The exporter selects a
render resource without compute programs, replaces the three public clustered
materials with conventional shaders, and locks the build to the low tier.
The original project is unchanged. See [compatibility builds](docs/COMPATIBILITY.md).

Read [the quality-profile documentation](docs/QUALITY_PROFILES.md) and
[public API reference](docs/API.md) for details. Native bridge requirements and
its internal Lua surface are documented in
[the native bridge reference](docs/NATIVE_BRIDGE.md).

> **TODO — native glTF surface modes:** Automatic opaque, alpha-mask, and
> transparent classification should ultimately be provided by Defold's import,
> material, and default PBR systems rather than implemented independently by
> DRP. The proposed engine/extension boundary is recorded in
> [Native glTF PBR Surface Modes](docs/GLTF_PBR_SURFACE_MODES.md). Until then,
> DRP model material slots use explicit clustered surface variants.

The runnable [Sponza clustered-shading example](examples/sponza/) is the
default bootstrap collection. Smaller cluster-assignment and quality API
examples remain available for focused testing.

Try [HDR bloom](drp/features/bloom/README.md) with the
[Helios gallery](examples/post_effects/README.md) or Sponza. Build with
`--settings examples/post_effects/bloom.settings` or
`--settings examples/sponza/bloom.settings`. Press **1** and **2** in Helios
to compare the same frame without and with bloom. Bloom defaults to off.

Try [auto exposure and eye adaptation](drp/features/exposure/README.md)
with `--settings examples/post_effects/exposure.settings`. Press **3** for
manual exposure, **4** for auto, and **Space** to change the lighting and
hold it. The Sponza preset is `--settings examples/sponza/exposure.settings`.

Try [depth of field](drp/features/dof/README.md) with
`--settings examples/post_effects/dof.settings`. Press **3**, **4** or **5**
to focus on the foreground frame, the Helios core or the rear lamps. Press
**6** for an automatic focus pull and **Space** to pause camera motion.
For a free camera, use `--settings examples/sponza/dof.settings`.

Try [color grading and LUTs](drp/features/grading/README.md) with
`--settings examples/post_effects/grading.settings` or
`--settings examples/sponza/grading.settings`. Press **3** to clear the
LUT, **4** for Amber, **5** for Cyan or **6** for Identity. Press **F1**
to adjust white balance, contrast, saturation, filter color and tonal ranges.

Try [vignette, film grain and dithering](drp/features/film/README.md) with
`--settings examples/post_effects/film.settings` or
`--settings examples/sponza/film.settings`. Press **3** to switch them off,
**4** for vignette, **5** for grain, **6** for dithering or **R** for all
three. Each effect is optional and uses the existing HDR presentation pass.

## Debug views

The Sponza and clustered examples include a shared debug panel: **F1** shows or
hides it, the **View** selector chooses a specific view, **F2/F3** cycle views,
and **F4** restores normal rendering. Views include filtered AO, raw AO, scene
depth, clustered-light occupancy, exposure metering and adaptation, focus
and blur layers, bloom
highlights and the reconstructed glow.
AO views show visibility directly: white is unoccluded, dark is occluded.
An unavailable view reports why; selecting it does not enable a disabled feature
or change runtime overrides. The panel also provides feature tabs with live
checkboxes, sliders, and choices for AO, HDR, exposure, DoF, bloom, grading, film
effects and clustered lighting. Control
edits update runtime overrides; per-control and per-feature resets restore the
profile's settings without clearing unrelated overrides.

The **Quality** selector switches between registered profiles and shows the
effective tier after capability fallback. Runtime overrides survive tier changes;
a `*` beside the profile name indicates active overrides.

Reuse `/drp/debug/debug.collection` in other scenes and merge the shipped
`/drp/debug/debug.input_binding` entries into your project's bindings, or remap
the overlay to existing actions. Both resources are included in the dependency.
The renderer draws the panel and texture views
after tone mapping. See [debug setup and controls](drp/debug/README.md), including
the message API for selecting views without the panel.

### Project-specific feature controls

The debug panel builds its tabs and widgets from each included feature's property
schema. Custom features can supply properties and debug views without changing
the UI. Select modules once in render-script initialization; included features
can still be toggled and adjusted at runtime. See
[feature selection and properties](drp/features/README.md#selecting-features-in-a-project)
for custom pipeline setup and matching render-resource dependencies.


## Project configuration

Choose the renderer under **Bootstrap → Render** in the editor. The first
three share the same render script and quality profiles. The choice controls
which GPU programs Defold includes in the build.

| Renderer | Use it for |
| --- | --- |
| `/drp/drp.render` | All features, including experimental L1 irradiance volumes. This is the default for Lightbaker's enable action. |
| `/drp/surface_gi.render` | Surface GI with full and adaptive receivers, moving objects and shadows. Leaves out L1. |
| `/drp/clustered.render` | Clustered lighting, AO and HDR without the GI programs. Leave `drp.gi_path` empty. |
| `/drp/compatibility.render` | Forward lighting for a [compatibility build](docs/COMPATIBILITY.md). |

Use the compiled `.renderc` path when editing `game.project` directly.

```ini
[bootstrap]
render = /drp/drp.renderc

[light]
max_count = 64

[shader]
exclude_gles_sm100 = 1

[drp]
default_profile = medium
fallback_profile = low
strict_capabilities = 0
```

With strict capabilities disabled, an unknown capability or limit does not
reject a profile. Explicitly unsupported features and insufficient binding,
workgroup, shared-memory, or uniform-buffer limits cause fallback. Strict mode
also rejects unknown required limits. Runtime settings are applied before
validating these requirements.

### Large light sets

Use [`drp.set_clustered_lights()`](docs/API.md#additional-clustered-lights)
to submit point and spot lights independently of the 64 engine light
components. The desktop profiles default to 64 lights per cluster. You can
raise the per-cluster budget to 256 for dense overlapping lights.

### Reuse GTAO depth for clustered lighting

To opt in, set `cluster_depth_mode = compute` in the `[drp]` section of
`game.project`. This replaces the opaque and masked cluster range draws with
one compute dispatch when matching GTAO depth is available. The default is
`raster`. See [cluster depth modes](drp/features/clustered/README.md#tile-depth-ranges)
for fallback behavior and custom renderer setup.

## Status

The configuration contracts, native SSBO bridge, clustered assignment,
engine glTF-based clustered shading, transparent ordering, and runtime
compatibility overrides are active. Automatically assigning a clustered
material from imported material metadata still needs an editor/build-pipeline
integration. HDR scene rendering supports manual or automatic exposure,
depth of field, bloom, color grading, ACES-style tone mapping, display LUTs, vignette, film
grain and 8-bit output dithering. GTAO supplies a linear-depth prepass,
analytic horizon integration, spatial filtering and indirect-light visibility,
independently of HDR and shadows. Surface GI provides shadows for
the first directional light and first spotlight. See the
[clustered feature README](drp/features/clustered/README.md) for the render
passes and [GI validation](docs/GI_VALIDATION.md) for results and limitations. Regression checks
and their commands are documented in [tests/README.md](tests/README.md).

## Future improvements / work

- **Shared scene/project shader data:** Provide a common shader include and a
  shared uniform buffer for values such as exposure, fog, global tint, and
  future shadow settings. Populate it from effective profile settings and
  accumulated runtime overrides after capability checks, so shaders receive
  the actual rendering state for that frame. Keep camera and per-pass data
  separate. Automatic binding for any shader declaring the block, similar to
  `LightBuffer`, would benefit from generic named global uniform-buffer support
  in Defold. DRP could initially supply the same data through render constants
  on each draw or compute dispatch. This is planned work, not an existing API.

---
