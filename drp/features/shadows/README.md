# Forward+ shadows

Forward+ shadows are opt-in on `feature-shadows-v2`. DRP 0.3.0 predates
this feature. In the [comparison scene](../../../examples/shadows/README.md),
press **5** to isolate the sun, then **1–3** to compare the sphere shadows.

## Enable shadows

Use an active scene camera and the clustered renderer. Add these settings to
`game.project` when submitting lights from a game script.

```ini
[bootstrap]
render = /drp/clustered.renderc

[script]
shared_state = 1

[drp]
default_profile = high
shadows_enabled = 1
shadows_quality = profile
shadows_distance = 100
```

At runtime, call `drp.set_feature_property("shadows.enabled", true)` in the
render script. Shadows require Forward+, float render targets, the DRP native
extension and eight fragment texture slots.

For [Surface GI](../gi/README.md#changing-the-light), use `/drp/surface_gi.renderc`
or `/drp/drp.renderc`. Both paths share the depth renderer. The bounce
calculation needs camera-independent world maps for the first engine sun
and spot. Direct shading uses the light's atlas entry when available and
falls back to its world map if it has one. The combined path needs 10
fragment texture slots, or 11 with a probe path. On a lower reported limit,
GI stays active and shadow diagnostics explain why the atlases were skipped.

## Select lights

Give each shadowed [clustered light](../../../docs/API.md#additional-clustered-lights)
a unique, stable `id` and set `shadow = true` or supply options.

```lua
local drp = require("drp.drp")
assert(drp.set_clustered_lights({
    { id = "sun", type = "directional", direction = vmath.vector3(0.5, -1, 0.6),
      color = vmath.vector3(1, 0.95, 0.85), shadow = { priority = 10, angular_diameter = 3 } },
    { id = "lamp", position = vmath.vector3(0, 3, 0), range = 10,
      color = vmath.vector3(1, 0.4, 0.1), intensity = 5, shadow = { source_radius = 0.18 } },
}))
```

For a Defold light component, attach [shadow_caster.script](shadow_caster.script)
beside the light and set its `light` URL (default `#light`) before initialization.
The adapter requires an engine and matching SDK with
`dmsdk/gamesys/components/comp_light.h`. Builds without this header can use
the Lua light records above. Register each light through one path only.

| Shadow option | Default | Effect |
| --- | --- | --- |
| `priority` | 0 | Higher values reserve space and updates first. |
| `angular_diameter` | 0.53 | Apparent sun diameter in degrees for directional PCSS. |
| `source_radius` | 0.05 | Point or spot emitter radius in scene units for PCSS. |
| `bias`, `normal_bias` | 0.35, 0.6 | Depth and surface normal offsets in shadow texels. |
| `cache` | `false` | Reuse unchanged views for static casters. |

Opaque, masked and skinned models cast shadows. Transparent surfaces receive
atlas shadows only. Caching defaults to off. With `cache = true`, call
`drp.invalidate_shadows()` whenever caster geometry, pose or alpha coverage
changes, including when a caster appears or disappears. For continuously
animated scenes, leave caching off.

Moving a light only requires submitting its new transform. Leave the cache
valid for stationary casters. DRP clears all dirty tiles together before
drawing any casters into a partially cached atlas. Press **M** in the
[example](../../../examples/shadows/README.md) to check this case.

Camera motion alone needs no invalidation. A cached cascade stays in place
while it covers the new frustum slice, blend region, filter margin and
upstream casters. Only changed views consume update budget. A light needs
all of its views to be valid before DRP samples it. See the [moving-camera
tests and GPU measurements](../../../docs/SHADOW_PROFILING.md).

## Screen-space contact shadows

Set `shadows_contact_lights = 1` under `[drp]` to fill small shadow gaps
near visible casters. The default is zero. At runtime, call
`drp.set_feature_property("shadows.contact_lights", 1)` in the render script.
Start with one high-priority sun. Increase the count to include more lights
or use the debug view `shadows.contacts` to check the affected pixels.

| Property under `shadows` | Default | Effect |
| --- | ---: | --- |
| `contact_lights` | 0 | Trace the first 0–3 admitted lights in priority order, breaking ties by stable ID. |
| `contact_length` | 0.3 | Maximum ray length in scene units, clipped at the local light. |
| `contact_steps` | 14 | Take 4–16 steps. Each covers at most one pixel on the main screen axis. |
| `contact_thickness` | 0.08 | Maximum depth gap in scene units before rejecting a foreground surface. |
| `contact_strength` | 0.85 | Maximum darkening, between 0 and 1. Zero skips the pass. |

Each ray tests the shared opaque, masked and skinned depth prepass. A
full-resolution RGBA8 target stores filtered AO in red and up to three
contact visibilities in the remaining channels. This adds no receiver
samplers. The cost includes a depth pass when GTAO is off. Custom renderers
need `drp_shadow_contacts` and the shared `drp_gtao_depth_*` materials
from [clustered.render](../../clustered.render).

Contacts only darken direct light. A receiver takes the darker of the
atlas and contact results. Offscreen and hidden casters rely on the
atlas. Thin silhouettes can lose contact detail as the camera moves.
Reduce thickness if unrelated surfaces darken each other. Check
`contact_count`, `contact_bytes` and `contact_reason` in diagnostics.

## Filter and budget

Set `shadows_quality` in the project or call
`drp.set_feature_property("shadows.quality", "pcss")` at runtime. The
`shadows.filter` override accepts `hard`, `pcf`, `pcss` or `pcss_high` and
preserves the profile budgets. Set it to `profile` to follow the preset.
PCF smooths edges over a fixed area. PCSS widens the penumbra as the gap
between caster and receiver grows. Point PCSS uses overlapping cube faces
with a two-texel visibility blend near edges and corners. Increase the
light's `source_radius` to soften the distant edge.

`shadows.max_pcss_point_lights` gives the highest-priority points PCSS
when a PCSS filter is selected. The default is two on High and four on
Ultra. Additional admitted points keep 3×3 PCF shadows. Set the budget
to zero for PCF on every point. Diagnostics report the active count in
`pcss_points`. Changing the allocation can invalidate cached point faces
because the two filters need different amounts of overlap.

### PCSS depth prepass

When at least one admitted PCSS light has a nonzero source size, the
standard Forward+ scene draws depth first. This lets the GPU reject hidden
surfaces before filtering shadows. It uses the scene's existing depth
attachment and current projection, including TAA jitter. Opaque, masked
and skinned surfaces participate. Transparent draws and Surface GI
captures keep their existing paths.

The extra geometry work pays off most with overlapping receivers.
To compare on a target device, set `shadows_depth_prepass = 0` under
`[drp]` or set `shadows.depth_prepass` to false at runtime. Check
`depth_primed` in the shadow diagnostics for the actual frame.
Custom renderers using this option need the three `drp_gtao_depth_*`
materials from [clustered.render](../../clustered.render). See the
[Sponza measurements](../../../docs/SHADOW_PROFILING.md#pcss-optimization).

### Profile defaults

| Profile | Filter | Cascades | Local lights | View updates per frame |
| --- | --- | --- | --- | --- |
| Medium | PCF | 2 | 4 | 32 |
| High | PCSS | 4 | 12 | 64 |
| Ultra | PCSS High | 4 | 24 | 80 |

Each spot needs one tile, a point needs six and a sun needs one per cascade.
Lights that exceed the budget still illuminate the scene. By default one
sun can cast shadows. For two suns on High, set
`shadows.max_shadowed_directional_lights` to 2 and
`shadows.directional_tile_size` to 512 to fit eight cascades in the
2048×2048 atlas. Use `shadows.distance` to limit directional coverage.

Inspect `shadows.directional`, `shadows.local` and `shadows.cascades` in
the [debug panel](../../debug/README.md). After drawing a frame, read
`drp.get_feature_diagnostics("shadows")` for atlas bytes, cached and updated
views, dropped lights and the reason shadows are inactive.
