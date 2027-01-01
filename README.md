# Defold Render Pipeline

Defold Render Pipeline (DRP) renders glTF scenes with Forward+ lighting,
surface global illumination, anti-aliasing and HDR camera effects. Choose a
quality profile and enable the effects you need. The [render graph](docs/RENDER_GRAPH.md)
orders their passes and shares resources such as scene depth.

## What's in DRP

| Area | Features |
| --- | --- |
| Scene rendering | [glTF PBR](drp/shaders/README.md) with opaque, masked and transparent surfaces, [clustered lights](drp/features/clustered/README.md), conventional forward rendering and [GTAO](drp/features/gtao/README.md). |
| [Forward+ shadows](drp/features/shadows/README.md) | Directional cascades, spot and point shadows, PCF, PCSS and optional screen-space contact shadows. Available on `feature-shadows-v2` only. DRP 0.3.0 predates this feature. |
| [Surface GI](drp/features/gi/README.md) | Up to four diffuse bounces, live lighting, sun and spot shadows, moving receivers, relightable reflection probes and optional screen-space reflections. |
| [Texture filtering](drp/features/textures/README.md) | Build-time mipmaps and runtime bilinear, trilinear or 2×–16× anisotropic filtering for surface materials. |
| [Anti-aliasing](drp/features/aa/README.md) | SMAA 1x or temporal AA with camera reprojection, velocity dilation, history rejection and optional model motion. |
| Light and lens | [HDR tone mapping](drp/features/hdr/README.md), [automatic exposure](drp/features/exposure/README.md), [motion blur](drp/features/motion_blur/README.md), [depth of field](drp/features/dof/README.md) with Low, High and Cinematic tiers, and [bloom](drp/features/bloom/README.md). |
| Color and film | [Color grading and PNG LUTs](drp/features/grading/README.md), [vignette, film grain and dithering](drp/features/film/README.md). |
| Development | [Pipeline settings and pass inspection](docs/RENDER_GRAPH.md), [live feature controls and debug views](drp/debug/README.md), and [regression tests](tests/README.md). |

## Try the 0.3.0 release

Add the [DRP 0.3.0 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/defold-render-pipeline-0.3.0.zip)
to **Project → Dependencies**. Fetch the libraries, reopen the project and
rebuild the native extension. See [Configuring a frame](#configuring-a-frame)
to enable camera effects, or try [Bridge and Helios](#examples-in-this-repository)
from a Git checkout.

Camera motion works without model history. Motion vectors for moving and
skinned models require a [matching engine and SDK](drp/features/aa/README.md#motion-vectors).
The optional [foliage and normal map filters](drp/features/textures/README.md#foliage-and-normal-maps)
require a compatible Bob or editor build.

### Surface GI examples

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. In Assets, right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. When the bake finishes, build and run. In Gallery, press **V** once for a low view, **Space** to shoot and **H** to compare reflection modes. **Z** isolates reflections.

Start with **High** and **Auto** in Gallery. Change
[GI quality](drp/features/gi/README.md#choosing-a-gi-profile) under **F1 → Surface GI**.
The [GPU memory guide](docs/GI_MEMORY.md) shows the cost of each profile.

For Surface GI in your project, also add the
[Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip)
to **Project → Dependencies**. Fetch the libraries and reopen the project.
Follow the [collection setup guide](drp/features/gi/README.md) and rebake
your source collection with Lightbaker 0.3.0 if upgrading from DRP 0.1.x.

Surface GI requires compute shaders, storage buffers, float targets and a build
with the DRP native extension. Both examples request OpenGL 4.3 for desktop
OpenGL. The first build needs access to a Defold native extension build server.

## Depth of field

[Depth of field](drp/features/dof/README.md) is opt-in and requires HDR.
Choose Low for a soft blur, High for disc bokeh or Cinematic for temporally
stabilized bokeh. Cinematic can share motion vectors with
[TAA](drp/features/aa/README.md) and also works with AA off.
In the [Helios example](examples/post_effects/README.md#depth-of-field),
press **R**, **9** and **M** to test stabilization on moving objects.

## Examples in this repository

The root `game.project` exports the library. Each [example](examples/README.md)
has its own project. For Bridge, Helios and Shadows, link or copy the checkout's
`drp/` directory into the example directory before opening it in Defold.

| Example | What to try |
| --- | --- |
| [Bridge](examples/antialiasing/README.md) | Compare SMAA, TAA and filtering on suspension cables. Toggle motion blur as a biplane flies past. |
| [Helios](examples/post_effects/README.md) | Compare bloom, exposure adaptation, LUTs, film effects and three depth of field tiers against bright lamps. |
| [Shadows](examples/shadows/README.md) | Compare hard shadows, PCF and PCSS. Press **M** for moving lights, **T** for contact shadows and **L** to test eleven lights. |
| [Gallery](examples/gallery/README.md) | Rotate the sun, launch moving objects and switch reflection modes. |
| [Cornell box](examples/cornell/README.md) | Isolate indirect light while adjusting a single lamp. |
| [Material Studio](examples/materials/README.md) | Compare roughness and reflection modes on porcelain, silver and gold. |

## Library packaging

The reusable library lives in `drp/`. Its `ext.manifest` and `src/` directory
provide the native extension alongside the Lua modules, render resources,
materials, shaders, and features. The repository's `game.project` exports this
single directory. The top-level files are the public Lua API (`drp.lua`), the
render script, the clustered and compatibility `.render` entry points, and the
extension manifest. Supporting Lua modules live in `drp/internal/`; applications
continue to use `require("drp.drp")`.

The root project exports the library with this setting.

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
glTF shaders directly without an asset-pbr dependency. Defold does not inherit
a library's project settings. Gallery uses Vantage for camera controls.
See [shader integration](drp/shaders/README.md) for the engine/DRP boundary and
material behavior when upgrading.

## Configuring a frame

With a bundled renderer, add settings to the existing `[drp]` section of
`game.project`. This example enables TAA, automatic exposure and bloom on
the default HDR profile.

```ini
[drp]
default_profile = medium
aa_method = taa
aa_quality = high
exposure_enabled = 1
bloom_enabled = 1
```

For a [custom render script](drp/features/README.md#selecting-features-in-a-project),
pass a `pipeline` table at initialization. Use the same feature and property
names as the debug panel. Keep the bundled script's frame callbacks.

```lua
local drp = require("drp.drp")

function init(self)
    assert(drp.initialize({
        quality = "medium",
        pipeline = {
            aa = { method = "taa", quality = "high" },
            exposure = true,
            bloom = true,
        },
    }))
end
```

In the render context, `drp.set_quality("high")` switches profiles and
`drp.set_feature_property("bloom.intensity", 0.2)` adjusts one control.
Changes take effect at the next `begin_frame()`, which the bundled script
calls automatically. Inspect `drp.get_render_graph()` after the frame starts
for pass order and resource readers. Check `drp.get_feature_diagnostics("aa")`
after rendering for the method that actually ran and any fallback reason.

### How effects combine

TAA resolves scene color before the camera effects. Automatic exposure
meters the sharp image. Depth of field shares the scene depth attachment
with TAA, and bloom reads the lens result. HDR presentation combines the
glow, exposure, grade, tone mapping and film effects in one draw. If you
choose SMAA instead of TAA, it runs on display color. Debug views and the
GUI draw last. The [graph guide](docs/RENDER_GRAPH.md) explains how to
declare dependencies for custom features.

AA and the additional HDR camera effects are opt-in. Two features depend
on specific engine or build tool versions.

- **Model motion** for rigid and skinned geometry requires the matching
  [motion-vector engine and SDK](drp/features/aa/README.md#motion-vectors).
  TAA falls back to camera motion without them, and to SMAA when temporal
  rendering is unavailable and SMAA is supported.
- **Mipmaps** come from the texture profile at build time. Start with
  [standard PBR mipmaps and 4× filtering](drp/features/textures/README.md).
  The optional surface profile for normal maps, linear-light color and
  foliage alpha coverage requires Bob or an editor with the mip filters
  proposed in [Defold #14164](https://github.com/defold/defold/issues/14164).

## Built-in profiles

| Profile | Lighting | Default ambient occlusion |
| --- | --- | --- |
| `low` | Conventional forward | Off |
| `medium` (default) | Forward+ with 96 px tiles and 16 depth slices | Medium GTAO |
| `high` | Forward+ with 64 px tiles and 24 depth slices | High GTAO |
| `ultra` (experimental) | Forward+ with 48 px tiles and 32 depth slices | Ultra GTAO |

Medium, High and Ultra enable clustered lighting, HDR tone mapping and
depth-aware ambient occlusion. Low uses conventional glTF materials and
defaults to LDR with AO off. Selecting High or Ultra alone does not enable
TAA or depth of field. Set `aa_method` and `dof_enabled` independently.
Texture filtering defaults to the material's own sampler settings.

For baked collections, [surface GI](drp/features/gi/README.md) adds
diffuse bounce, adjustable fixed lights and shadow maps for the first live
sun and spotlight. Moving models and animated characters can share eight
spherical proxies for bounce and occlusion. Lightbaker's generated settings
activate GI. Start with the [Cornell box](examples/cornell/README.md) to
adjust one lamp and isolate its bounce. In the [standalone Gallery](examples/gallery/README.md)
you can rotate the sun and launch moving objects.

Devices without compute/SSBO support need a **compatibility build**. Defold loads
render and model shader resources before the Lua quality fallback can run.
Point the exporter at a game project that contains its own `drp/` directory.

```sh
python3 tools/prepare_compatibility.py --project /path/to/your-game --output /tmp/drp-compatibility
```

Build that directory with Bob or open it in Defold. The exporter selects a
render resource without compute programs, replaces the three public clustered
materials with conventional shaders, and locks the build to the low tier.
The original project is unchanged. See [compatibility builds](docs/COMPATIBILITY.md).

See [quality profiles](docs/QUALITY_PROFILES.md) and the
[Lua API](docs/API.md#capabilities) for how DRP checks device capabilities.
When adding models to an example, choose an explicit [opaque, mask or
transparent material](drp/shaders/README.md#surface-coverage) for each slot.

## Debug views

In Gallery and Cornell, press **F1** to show or hide the debug panel.
Use **View** to select a view, **F2/F3** to cycle views and **F4** to
restore normal rendering. Use the feature tabs to tune lighting, AA,
texture filtering and camera effects. Inspect scene depth, AO, cluster occupancy, GI, SMAA edges, model
motion, the exposure meter, bokeh layers and bloom. An unavailable view
reports why and leaves the feature's settings unchanged. Reset a control
or a feature to clear only its runtime overrides.

The **Quality** selector switches between registered profiles and shows the
effective tier after capability fallback. Runtime overrides survive tier changes.
A `*` beside the profile name indicates active overrides.

Reuse `/drp/debug/debug.collection` in other scenes and merge the shipped
`/drp/debug/debug.input_binding` entries into your project's bindings, or remap
the overlay to existing actions. Both resources are included in the dependency.
The renderer draws the panel and texture views
after tone mapping. See [debug setup and controls](drp/debug/README.md), including
the message API for selecting views without the panel.

### Project-specific feature controls

The debug panel builds its tabs and widgets from each included feature's property
schema. Custom features can supply properties and debug views without changing
the UI. Select modules once in render-script initialization. Included features
can still be toggled and adjusted at runtime. See
[feature selection and properties](drp/features/README.md#selecting-features-in-a-project)
for custom pipeline setup and matching render-resource dependencies.


## Project configuration

Choose the renderer under **Bootstrap → Render** in the editor. The first
three share the same render script and quality profiles. The choice controls
which GPU programs Defold includes in the build. All four include the AA and
camera effect materials. Each effect still checks device support at runtime.

| Renderer | Use it for |
| --- | --- |
| `/drp/drp.render` | All features, including experimental L1 irradiance volumes. This is the default for Lightbaker's enable action. |
| `/drp/surface_gi.render` | Surface GI with full and adaptive receivers, moving objects and shadows. Leaves out L1. |
| `/drp/clustered.render` | Clustered lighting, standalone shadows, AO and HDR without the GI programs. Leave `drp.gi_path` empty. |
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
to submit directional, point and spot lights independently of the 64 engine light
components. The desktop profiles default to 64 lights per cluster. You can
raise the per-cluster budget to 256 for dense overlapping lights.

For [Forward+ shadows](drp/features/shadows/README.md), set
`shadows_enabled = 1` under `[drp]` and give each shadowed light a stable
`id` and `shadow = true`. With Surface GI, these shadows affect direct
lighting. The bounce calculation keeps its camera-independent shadow maps.
PCSS primes scene depth by default to skip hidden receivers. Set
`shadows_depth_prepass = 0` to compare on your device. See the
[shadow measurements](docs/SHADOW_PROFILING.md#pcss-optimization) for GPU
timings and moving-camera comparisons.

### Reuse GTAO depth for clustered lighting

To opt in, set `cluster_depth_mode = compute` in the `[drp]` section of
`game.project`. This replaces the opaque and masked cluster range draws with
one compute dispatch when matching GTAO depth is available. The default `auto`
uses the full grid with active atlases or supplementary lights requesting
shadows. It uses raster depth ranges otherwise. Surface GI always uses the full grid. See [cluster depth modes](drp/features/clustered/README.md#tile-depth-ranges)
for fallback behavior and custom renderer setup.

## Limitations and validation

Select the [surface material](drp/shaders/README.md#surface-coverage) for
each imported model slot manually. Surface GI provides live shadow maps
for the first directional light and first spotlight. See
[GI validation](docs/GI_VALIDATION.md) for measured results and limitations
and [regression checks](tests/README.md) for test commands.

### Planned shader data sharing

A common shader include could expose a shared uniform buffer for exposure,
fog, tint and shadow settings. It would use the effective settings after
capability checks and runtime overrides,
keeping camera and per-pass data separate. Automatic binding would benefit
from generic named global uniform buffers in Defold.
