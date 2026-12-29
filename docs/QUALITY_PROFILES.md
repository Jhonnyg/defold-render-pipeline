# Quality Profiles

## Resolution order

DRP resolves configuration in this order:

```text
extension defaults
    -> selected profile inheritance
    -> platform override
    -> pipeline properties
    -> runtime settings overrides
    -> capability check and fallback to another profile if needed
```

The requested profile expresses the application's intent. The effective profile
is what the current device can run.

## Inheritance

Profiles may derive from one parent through `extends`. Settings and platform
overrides are merged recursively. Requirements declared by a child replace the
inherited requirements list, while omitted requirements are inherited.

The built-in chain is:

```text
low <- medium <- high <- ultra
```

`medium` is the default request; `low` is the portable fallback. These replace
the previous profile IDs `balanced` and `compatibility`, respectively. Update
`drp.default_profile`, `drp.fallback_profile`, calls to `drp.set_quality()`, and
custom profiles' `extends`/`fallback` fields to use the new IDs. Direct internal
module imports likewise use `drp.profiles.medium` and `drp.profiles.low`.
The `/drp/compatibility.render` resource and compatibility build/preset names
still describe the portable renderer configuration.

`medium`, `high`, and `ultra` currently select the Forward+ clustered path.
All three default to 64 lights per cluster on desktop. Set
`lighting.max_lights_per_cluster` from 1 to 256 to change the overlap
budget. The effective value also depends on the device storage range.
The engine-owned `LightBuffer` holds up to 64 component lights. Keep
`[light] max_count = 64` for that binding. Additional scene lights use the
[clustered light API](API.md#additional-clustered-lights) and a storage buffer.
The assignment shader uses 64 threads and 2,320 bytes of workgroup memory.
Actual engine glTF-based clustered shading is the default for these profiles;
`lighting.cluster_debug = true` replaces it with the assignment heatmap.

Inheritance cycles and missing parents are reported during resolution.

## Capability fallback

Profiles declare required feature names:

```lua
requirements = {
    "compute_shaders",
    "storage_buffers",
}
```

If a required capability is explicitly `false`, DRP follows the profile's
`fallback` field. In strict mode, an unknown (`nil`) capability also triggers
fallback.

Fallbacks continue until DRP finds a supported profile or reaches an error. The
resolution record retains human-readable reasons for every rejected profile.

## Platform overrides

Platform overrides are applied after inheritance and before capability checks:

```lua
platform_overrides = {
    html5 = {
        settings = {
            lighting = {
                max_lights_per_cluster = 48,
            },
        },
    },
}
```

Supported platform names are normalized to lowercase names such as `android`,
`html5`, `ios`, `linux`, `macos`, and `windows`.

## Activation

`drp.set_quality()` only queues an already validated resolution. The render
script commits it through `drp.begin_frame()`. This separation is required once
profile changes reallocate render targets, histories, atlases, and storage
buffers.

## Runtime overrides

Runtime overrides are merged onto the effective profile's `settings` table.
They do not mutate the registered profile and survive profile switches until
cleared.

For example:

```lua
drp.set_runtime_overrides({
    rendering = {
        render_scale = 0.85,
    },
})
```

## Adding a project profile

```lua
local drp = require("drp.drp")
local profile = require("main.render_profiles.cinematic")

local ok, err = drp.register_profile(profile.name, profile)
assert(ok, err)
```

Register custom profiles before requesting them. A future editor integration can
compile profile assets into the same runtime representation.

## HDR settings

`rendering.hdr` enables a linear RGBA16F scene target and a final ACES-style
tone-map/sRGB pass. It is true for medium/high/ultra and false for low.
`rendering.hdr_exposure` defaults to 0 EV and can be changed through the same
runtime override API, without reallocating the target. HDR can also be enabled
for the compatibility path on supported devices.

HDR availability is independent of clustered lighting: unavailable native
fullscreen support or an unsupported floating-point target falls back to direct
LDR while retaining the selected lighting profile. Strict capability mode requires an explicit positive
`float_render_targets` capability; non-strict mode attempts allocation when it
is unknown. The cluster heatmap always bypasses tone mapping.

## Auto exposure settings

Auto exposure defaults to off at every quality level. Enable `exposure.enabled`
with HDR active. Use `exposure.min_ev` and `exposure.max_ev` to constrain the
automatic correction. `rendering.hdr_exposure` then adds compensation.
See [metering and adaptation](../drp/features/exposure/README.md).

## Depth of field settings

Depth of field defaults to off in every profile. Enable `post.dof` with HDR
active, or set `dof_enabled = 1` under `[drp]` in `game.project`.
The lens quality is independent of the pipeline profile. Set `dof_quality`
to `low` for a quarter-resolution blur, `high` (default) for disc bokeh or
`cinematic` for temporal stabilization. At runtime use `dof.quality`.
Cinematic can request shared model velocity independently of TAA through
`dof_motion_vectors` (default on).
By default the lens focuses at 3 m with a 36 mm sensor width and f/2.8
aperture. `dof.max_blur_radius` defaults to 24 pixels at 1080p and scales
with viewport height up to 64 pixels. `dof.foreground` and `dof.background`
both default to true. See [depth of field](../drp/features/dof/README.md).

## Bloom settings

Bloom defaults to off for every profile. Set `bloom.enabled = true` with
HDR enabled. The `bloom.quality` setting selects `high` (half resolution)
or `low` (quarter resolution) independently of the rendering profile.
See [bloom controls and target sizes](../drp/features/bloom/README.md).

## Color grading settings

Grading defaults to off for every profile. Set `grading.enabled = true`
with HDR active. `grading.strength` controls the entire grade and
`grading.lut_strength` controls the selected lookup texture within it.
Both default to 1. The other controls default to a neutral transform.
See [color grading and LUTs](../drp/features/grading/README.md).

## Film settings

The switches `film.vignette_enabled`, `film.grain_enabled` and
`film.dither_enabled` default to off in every profile. With HDR active,
enable any combination. For example, set `film_dither_enabled = 1` under `[drp]` in
`game.project` to reduce banding without adding animated grain.
See [film effects](../drp/features/film/README.md) for defaults and ranges.
## Anti-aliasing settings

Set `antialiasing.method` to `"off"`, `"smaa"` or `"taa"` and `antialiasing.quality` to
`"high"` or `"ultra"` in the profile's settings. The bundled profiles inherit
`drp.aa_method` and `drp.aa_quality` from `game.project`, defaulting to Off and
High. The preset is independent of the lighting tier. TAA uses model motion
when the runtime supports it. Set `antialiasing.motion_vectors = false` in a
profile or `aa_motion_vectors = 0` under `[drp]` to use only camera motion. See
[anti-aliasing](../drp/features/aa/README.md) for costs and fallbacks.

## Texture filtering settings

All lighting tiers inherit `drp.texture_filtering` from `game.project`.
Set `textures.filtering` in a profile to select `"material"` (the default),
`"bilinear"`, `"trilinear"`, `"2x"`, `"4x"`, `"8x"` or `"16x"`. The last five
choices need [mipmaps built into the images](../drp/features/textures/README.md).

## Ambient occlusion settings

`post.gtao` enables GTAO independently of HDR or the clustered path. Medium,
high and ultra enable it at half resolution, with medium/high/ultra sampling
budgets respectively. Low defaults to off and can opt in. Set
`gtao_radius` in scene units; `gtao_intensity`, `gtao_power`, `gtao_bias`,
`gtao_quality` and `gtao_resolution` control appearance and cost.

The feature falls back to unoccluded ambient lighting when float targets or
native fullscreen submission are unavailable, without changing the effective
lighting profile. It is bypassed in cluster-debug mode. See
[GTAO settings and availability](../drp/features/gtao/README.md).
