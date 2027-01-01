# DRP Lua API

The public entry point is:

```lua
local drp = require("drp.drp")
```

Modules under `drp/internal/` are implementation details, not public API.

## Lifecycle

### `drp.initialize(options)`

Initializes the singleton pipeline state. Repeated calls without `pipeline` or `features`
return the current state. Feature selection is startup-only in the render script;
attempting to supply a new feature list after initialization returns an error.

Supported options:

| Field | Type | Purpose |
| --- | --- | --- |
| `pipeline` | table | [Feature properties](RENDER_GRAPH.md) applied above profile defaults and below runtime settings. |
| `features` | table[] | Registered feature modules; omitted uses the default preset, `{}` selects none. Configure in the render script. |
| `quality` | string | Initial requested profile. |
| `platform` | string | Overrides platform detection. Useful in tests. |
| `capabilities` | table | Capability fields applied over native detection, primarily for tests or application-enforced limits. |
| `strict_capabilities` | boolean | Treat unknown required capabilities as unsupported. |
| `overrides` | table | Runtime settings merged onto the resolved profile. |

Returns a state table, or `nil, error`. State includes `features`, an ordered list
of included feature names, labels, and capability requirements. See
[project feature selection](../drp/features/README.md#selecting-features-in-a-project)
for render-script and resource setup.

### `drp.get_render_graph()`

After the first frame begins, returns a defensive snapshot of passes, resources,
culled passes and plan generation. See [the render graph](RENDER_GRAPH.md).
Returns `nil` outside an active frame sequence.

### `drp.begin_frame(dt)`

Commits a pending profile transition at the start of a frame. Returns a
transition table if a change was activated, otherwise `nil`.

The bundled render script calls this automatically. Deferring activation keeps
future render-target and GPU-buffer reallocations away from mid-frame state.

### `drp.finalize()`

Call from a render-script callback for explicit runtime teardown. Defold render
scripts have no `final()` callback. Engine/native-extension teardown handles
application exit.

Clears pipeline state, resource declarations, and listeners.

### `drp.reload()`

Re-resolves the requested profile and queues it for the next frame. This is the
initial hot-reload hook.

## Quality profiles

### `drp.set_quality(name)`

Validates and resolves the requested profile immediately, then queues it for
activation by `begin_frame()`. Returns the resolved request, or `nil, error`.

### `drp.get_requested_quality()`

Returns the latest requested profile name, including a pending request.

### `drp.get_effective_quality()`

Returns the currently active profile after capability fallback.

### `drp.get_active_profile()`

Returns a defensive copy of the active resolved profile.

### `drp.get_profile(name)` and `drp.get_profile_names()`

Inspect registered profile definitions. Returned tables are defensive copies.

### `drp.register_profile(name, profile)`

Registers or replaces a profile. The definition supports:

```lua
{
    name = "custom",
    description = "Project-specific profile",
    extends = "medium",
    fallback = "low",
    requirements = { "compute_shaders" },
    settings = {},
    platform_overrides = {},
}
```

Profile names must start with a lowercase letter and contain only lowercase
letters, numbers, underscores, or hyphens.

### `drp.unregister_profile(name)`

Removes a profile. Built-in profiles can technically be removed, but
applications should normally leave them registered.

## Runtime settings

### `drp.set_runtime_overrides(overrides)`

Recursively merges supplied fields into the current runtime overrides and
queues a re-resolution of the latest requested profile. Omitted fields retain
their overrides, including fields in nested tables. Arrays and scalar values
replace their fields; `false` is an explicit override. Inputs are copied, so
later changes to the supplied table do not affect DRP. Passing `{}` preserves
existing overrides.

### `drp.clear_runtime_overrides(path)`

Omitting `path` or passing `nil` clears all overrides. A string clears the
field or subtree at that dot-separated path, restoring the profile's values
while preserving unrelated overrides. Missing paths leave overrides unchanged.
Paths cannot be empty or contain whitespace or empty segments. Arrays are
replaced or cleared as whole fields, rather than addressed by element index.

```lua
drp.set_runtime_overrides({ rendering = { hdr = true, hdr_exposure = 1.0 } })
drp.set_runtime_overrides({ rendering = { hdr_exposure = 2.0 } }) -- keeps hdr = true
drp.clear_runtime_overrides("rendering.hdr_exposure") -- restore profile exposure
drp.clear_runtime_overrides("rendering") -- clear the rendering subtree
drp.clear_runtime_overrides(nil) -- clear everything; same as calling with no argument
```

Both functions validate the resulting profile before accepting the change and
activate it at the next frame boundary. Failed changes preserve existing
overrides and any pending quality request.

Runtime overrides are intentionally profile-independent. Camera overrides will
be a separate layer when camera integration is added.

## Capabilities

### `drp.get_capabilities()`

Returns a defensive copy of the current capability record.

### `drp.set_capabilities(overrides)`

Re-detects capabilities using the supplied overrides and queues the current
quality request for re-resolution.

Capability values use three states:

| Value | Meaning |
| --- | --- |
| `true` | Confirmed supported. |
| `false` | Confirmed unsupported. |
| `nil` | Unknown to the current provider. |

When the native bridge is loaded, it reports the active adapter, compute and
storage-buffer support, related graphics features, and device limits. Explicit
values passed to `initialize()` or `set_capabilities()` take precedence. Fields
that the public engine API cannot query yet, such as float render-target support,
remain `nil`. Forward+ resolution also checks storage binding counts,
compute workgroup dimensions and invocations, shared memory, and the LightBuffer
uniform range. Insufficient values trigger profile fallback; unknown required
limits trigger fallback in strict mode. Compatibility exports report
`features.clustered_resources = false`, which runtime capability overrides
cannot enable again. See [compatibility builds](COMPATIBILITY.md).

DRP feature modules use the [internal storage-buffer bridge](../drp/internal/native.lua).
Application code can use the public capabilities and diagnostics APIs above.

## Notifications

### `drp.on_quality_changed(callback)`

Registers a callback invoked after a pending profile becomes active. Returns a
numeric listener handle.

The callback receives:

```lua
{
    frame = 42,
    dt = 0.016,
    previous = resolved_profile_request,
    current = resolved_profile_request,
}
```

### `drp.remove_quality_listener(handle)`

Removes a previously registered callback.

## State inspection

### `drp.get_state()`

Returns a defensive snapshot containing initialization state, frame number,
requested quality, effective quality, pending request, active profile, and
capabilities.

### `drp.get_feature_diagnostics(name)`

Returns a defensive snapshot of CPU-visible diagnostics for a feature. The
supported names include `"clustered"`, `"hdr"`, `"exposure"`, `"motion_blur"`, `"dof"`, `"bloom"`,
`"grading"`, `"film"`, `"gtao"`, `"aa"`, `"textures"` and `"gi"`. The clustered record contains the grid,
effective capacities, per-buffer byte sizes, total storage use, whether device
limits clamped the profile, and a conservative maximum assignment workload.

```lua
local cluster = drp.get_feature_diagnostics("clustered")
print(cluster.cluster_count, cluster.storage_bytes)
```

Exact occupancy, dropped-light, and overflowing-cluster counters are produced
on the GPU. Until Defold exposes asynchronous storage-buffer readback, inspect
those values through `lighting.cluster_debug` or the shared cluster-occupancy
view; magenta identifies overflow. See [debug controls](../drp/debug/README.md)
for the reusable panel, keybindings, and message API.

## Additional clustered lights

`drp.set_clustered_lights(records)` replaces the scene's supplementary point,
spot and directional lights. Call it when lighting changes, from the render
context or a game script using `[script] shared_state = 1`. DRP uploads a snapshot
at the next clustered pass. To remove the lights, pass an empty array.
Invalid records return `nil, error` and preserve the previous snapshot.
Directional records and standalone shadows are new on `feature-shadows-v2`
and unavailable in DRP 0.3.0.

```lua
local drp = require("drp.drp")
assert(drp.set_clustered_lights({
    {id = "sun", type = "directional", direction = vmath.vector3(.5, -1, .6),
     color = vmath.vector3(1, .95, .85), shadow = {angular_diameter = 3}},
    {position = vmath.vector3(0, 3, 0), color = vmath.vector3(1, .7, .4),
     range = 12, intensity = 5, id = "lamp", shadow = true},
    {position = vmath.vector3(10, 8, 0), color = vmath.vector3(.6, .8, 1),
     range = 22, intensity = 9, direction = vmath.vector3(0, -1, 0),
     inner_angle = math.rad(30), outer_angle = math.rad(60),
     id = "spot", shadow = {source_radius = .2, priority = 5}},
}))
```

Position and direction are world-space vectors. Color is linear RGB. Intensity
defaults to one. Directional lights require `type = "directional"` and a
nonzero direction. Points and spots require a position and positive range.
Omit direction for points. Spots use a nonzero direction and full cone
angles in radians with
`0 <= inner_angle <= outer_angle <= pi` and a positive outer angle.
Shadowed spots require `outer_angle < pi`.

Enable [Forward+ shadows](../drp/features/shadows/README.md) with
`shadows_enabled = 1` under `[drp]`. Set `shadow = true` for defaults or
pass a table of options. Each shadowed light needs a stable, unique `id`
(nonempty string or finite number). Use `cache = true` only for static
casters and call `drp.invalidate_shadows()` whenever caster geometry or
alpha coverage changes. The call invalidates all cached atlas views. Camera
motion alone needs no invalidation. The renderer checks each cascade for
coverage and charges only changed views against the frame update budget.

Use `shadow = { source_radius = 0.2, priority = 5 }` for a point or spot
emitter with a radius of 0.2 scene units. PCSS point filtering and optional
[contact shadows](../drp/features/shadows/README.md#screen-space-contact-shadows)
use priority order. Set `shadows_contact_lights = 1` under `[drp]` for one
contact light, or adjust `shadows.contact_lights` at runtime.

With the standard Forward+ renderer, supplementary lights illuminate
conventional opaque glTF models and skinned receivers even when shadows
are off. Custom renderers need the `drp_clustered_skinned` and
`drp_cluster_depth_skinned` resources from [clustered.render](../drp/clustered.render)
for skinned shading and raster depth ranges.

This API adds direct Forward+ lighting. Defold components still drive
ambient lighting and the Surface GI bounce calculation. In a GI scene the
atlas controls direct visibility for registered lights. GI uses the first
engine sun and spot for its world-space shadow maps. Avoid
submitting the same light through both paths. Forward-only profiles ignore
the extra lights.
Custom clustered shaders that read the compact list should call
`drp_sample_cluster_light(id, view_position, view_matrix, direction, radiance)`
from `/drp/shaders/clustered_pbr.glsl`. It returns true for directional lights.
IDs starting at 64 refer to the supplementary records and cannot be used to
index the engine uniform array.

The assignment workgroup processes successive batches of 64 candidates for
each active cluster. The shared SSBO holds 48 bytes per supplementary light,
optional shadow metadata and four bytes per reserved cluster index. Allocation
grows with demand up to the device storage-buffer limit. If the records
cannot be uploaded, the renderer retains engine lights and reports the failure.
Check `local_light_count` and `local_light_bytes` in the clustered diagnostics.
Increasing the per-cluster budget costs memory even where few lights overlap.
To allow up to 256 overlapping lights per cluster, call this from the render
context after initialization.

```lua
assert(drp.set_runtime_overrides({lighting = {max_lights_per_cluster = 256}}))
```

The overflow heatmap shows clusters where candidate lights had to be ranked
and dropped. The list retains the highest estimated contributions, giving
priority to the directional lights. For very large scenes, stream relevant
lights in batches as their regions load. CPU scene selection and GPU assignment
do different work.

## HDR rendering

Select `/drp/drp.render` as the renderer; the native extension supplies the
fullscreen geometry without a scene game object. `medium`, `high`, and
`ultra` enable HDR. The low profile defaults to direct LDR output.

```lua
assert(drp.set_runtime_overrides({
    rendering = { hdr = true, hdr_exposure = 1.0 },
}))
local hdr = drp.get_feature_diagnostics("hdr")
```

`hdr_exposure` is manual EV, defaults to 0, and is clamped to [-16, 16]. Changes
activate at frame boundaries. `hdr = false` restores direct LDR output.
Diagnostics report `enabled`, `available`, `reason`, `width`, `height`,
`exposure`, `tone_mapper`, `color_format`, and `color_bytes`.
`color_bytes` excludes the backend-dependent depth attachment. Unavailable native
fullscreen support or unsupported targets disable HDR while retaining scene
rendering. A failed fullscreen submission uses LDR for that frame and retries
on the next frame without reallocating the target.
See [HDR](../drp/features/hdr/README.md) for material and custom-render integration.

## Auto exposure

With HDR active, enable the meter in the render context. The existing
`rendering.hdr_exposure` setting then provides compensation in stops.

```lua
drp.set_runtime_overrides({
    exposure = { enabled = true, min_ev = -4, max_ev = 3,
                 brighten_time = 1.0, darken_time = 0.25, center_weight = 0.5 },
})
local exposure = drp.get_feature_diagnostics("exposure")
```

The time settings are half-lives in seconds. A change of camera component
resets the meter. For a cut using the same camera, send
`msg.post("@render:", "drp_reset_exposure")` from a game script.
See [auto exposure](../drp/features/exposure/README.md) for metering,
diagnostics, debug views and fallback behavior.

## Motion blur

Enable `pipeline.motion_blur` with HDR. AA is optional. Runtime changes take
effect at the next frame boundary.

```lua
assert(drp.set_runtime_overrides({
    motion_blur = { enabled = true, shutter_angle = 180, max_radius = 16, motion_vectors = true },
}))
```

Call `drp.reset_motion_blur()` before `begin_frame` for a camera cut.
From a game script, send `msg.post("@render:", "drp_reset_motion_blur")`.
Check `drp.get_feature_diagnostics("motion_blur")` for `history_valid`,
`motion_vectors`, `transparent`, `motion_reason`, `passes` and `target_bytes`.
Set `motion_blur.transparent` to `false` to keep the motion of the surface
behind blended materials.
See [motion blur](../drp/features/motion_blur/README.md) for units and dependencies.

## Depth of field

Use a perspective camera with HDR active. The switch is `post.dof` and the
lens settings live under `dof`. Focus distance is in metres.

```lua
assert(drp.set_runtime_overrides({
    post = { dof = true },
    dof = { quality = "high", focus_distance = 3, aperture = 2.8, sensor_width = 36 },
}))
assert(drp.set_feature_property("dof.quality", "low"))
```

Use `"low"` for soft separable blur, `"high"` (default) for disc bokeh or
`"cinematic"` for disc bokeh with separate near and far histories.
Call `drp.reset_dof_history()` before the next frame after a scripted cut.
Switching tiers preserves focus, aperture, radius cap and field settings.
After the next frame, `drp.get_feature_diagnostics("dof")` reports `quality`, the
derived `focal_length` in millimetres, `passes` and `target_bytes`.
While active, Low reports the maximum color samples per axis in `axis_taps`.
High and Cinematic report `gather_taps` and `pyramid_levels` per field.
For Cinematic, `temporal` reports whether history ran. Check `temporal_reason`
for a fallback to spatial filtering. `history_samples`, `history_bytes` and
`motion_vectors` report accumulation, persistent storage and model motion.
If `available` is false, check `reason`. See
[depth of field](../drp/features/dof/README.md).

## Bloom

With HDR active, enable bloom through the existing runtime override API.

```lua
assert(drp.set_runtime_overrides({
    bloom = { enabled = true, quality = "high", intensity = 0.15,
              threshold = 1.0, soft_knee = 0.5, radius = 0.7 },
}))
local bloom = drp.get_feature_diagnostics("bloom")
```

Settings take effect at the next frame boundary. See [bloom](../drp/features/bloom/README.md)
for tint, presets, debug views, memory estimates and fallback behavior.

## Color grading

With HDR active, enable the feature in the render context. Linear controls
and a display LUT can be used independently.

```lua
assert(drp.set_runtime_overrides({
    grading = { enabled = true, contrast = 1.05, saturation = 0.9, lut_strength = 0.7 },
}))
local grading = drp.get_feature_diagnostics("grading")
```

### `drp.set_color_lut(texture)`

Call from a game script with a loaded texture property or compiled
`.texturec` resource path. The function posts a `drp_set_color_lut` message
to the renderer. Pass nil to restore the profile or project selection.
The caller owns the texture's lifetime. See [color grading and LUTs](../drp/features/grading/README.md)
for an example, supported PNG layout, controls and diagnostic fields.

## Film effects

With HDR active, enable vignette, film grain and dithering independently.
Changes take effect at the next frame boundary.

```lua
assert(drp.set_runtime_overrides({
    film = {
        vignette_enabled = true, vignette_intensity = 0.25,
        grain_enabled = true, grain_intensity = 0.1,
        dither_enabled = true,
    },
}))
```

After rendering, `drp.get_feature_diagnostics("film")` reports `enabled`
when any switch is on and `available` when the feature supplied settings
to this frame's HDR draw. Check `reason` if the effects are inactive.
See [film effects](../drp/features/film/README.md) for all controls.

## Anti-aliasing

All bundled renderers support optional [SMAA 1x and TAA](../drp/features/aa/README.md).
Use these properties in the render script to queue changes for the next frame.

```lua
assert(drp.set_feature_property("aa.method", "taa"))   -- off, smaa or taa
assert(drp.set_feature_property("aa.quality", "high")) -- high or ultra
assert(drp.set_feature_property("aa.motion_vectors", true))
```

After rendering, `drp.get_feature_diagnostics("aa")` reports `enabled` for the
request, `available` for this frame, the effective `method`, selected `quality`
and a `reason` when inactive. The record also includes allocated `width` and
`height`, estimated `target_bytes` including any LDR depth, and cached
`lookup_bytes`. Use `drp.clear_runtime_overrides("antialiasing")` to restore
the profile and project settings.

TAA reports `history_samples` up to the jitter cycle length. The boolean
`motion_vectors` reports use of the model pass. If false during TAA,
`motion_reason` explains why only camera motion was available.
See [model history requirements](../drp/features/aa/README.md#motion-vectors).
If the effective
method is SMAA after requesting TAA, check `fallback_reason`. On a camera cut,
call `drp.reset_aa_history()` in the render script before `begin_frame`, or send
`msg.post("@render:", "drp_reset_aa_history")` from the game script.

## Texture filtering

Use `drp.set_feature_property("textures.filtering", "4x")` after initialization.
The [Textures feature](../drp/features/textures/README.md) applies changes at
the next frame boundary. Use `drp.clear_runtime_overrides("textures")` to reset.

`drp.get_feature_diagnostics("textures")` reports `available`, `reason`, active
`filtering`, the requested `max_anisotropy` before hardware limits, the number
of overridden samplers in `sampler_count` and the configured `texture_profile`
path. It cannot inspect individual textures' mip counts.

## Ambient occlusion

`post.gtao` enables GTAO with the bundled renderer. Medium/high/ultra enable
it automatically; low can opt in without HDR or compute shaders.
No scene game object is required. Set radius in scene units and inspect the
feature's effective availability after the render frame:

```lua
assert(drp.set_runtime_overrides({ post = { gtao = true, gtao_radius = 0.5 } }))
local ao = drp.get_feature_diagnostics("gtao")
```

Diagnostics include `enabled`, `available`, `reason`, `width`, `height`,
`raw_width`, `raw_height`, `quality`, `resolution`, `radius`, `intensity`,
`power`, `bias`, `slices`, `steps`, `temporal`, `depth_format`, `ao_format`, and
`estimated_target_bytes`. `temporal` is currently false. See
[GTAO](../drp/features/gtao/README.md) for settings, requirements and limitations.

AO can also be inspected without scene lighting using the filtered AO, raw AO,
and scene-depth [debug views](../drp/debug/README.md).

## Feature properties

### `drp.get_feature_properties()`

Returns defensive copies of the configured registry's property descriptors, each
with a namespaced `id`, current configured `value`, and `overridden` flag. Includes
properties hidden from the debug UI (`ui = false`). Returns an empty array before
initialization or after finalization.

### `drp.set_feature_property(id, value)`

Validates the value against the included feature's property schema and merges it
into runtime overrides. Numeric values clamp to `limits`, independently of UI
slider ranges; integer properties round to the nearest integer. Invalid IDs,
types, non-finite numbers, and unsupported enum options return `nil, error`
without changing pending settings. Successful edits return a quality resolution
and apply at the next frame boundary. Reset with `clear_runtime_overrides(path)`.

```lua
-- In the render context, after initialization:
local resolution, err = drp.set_feature_property("gtao.radius", 20)
assert(resolution, err) -- Valid even though the debug slider ends at 10.
```

These APIs inspect/change the registry in the caller's Lua context. Configure
features in the render script and use the debug message transport from a GUI or
game script when contexts are separate. The shared debug collection handles this
automatically. See the [property schema](../drp/features/README.md#feature-property-schema).
