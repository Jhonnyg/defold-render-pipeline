# HDR bloom

Bloom spreads light from bright parts of the scene into neighboring pixels.
It defaults to off. Try the [Helios gallery](../../../examples/post_effects/README.md)
with **1** and **2** to toggle it, or build Sponza with
`--settings examples/sponza/bloom.settings`.

## Enable it

Add these defaults to the existing `[drp]` section of `game.project`.

```ini
[drp]
bloom_enabled = 1
bloom_quality = high
bloom_intensity = 0.15
bloom_threshold = 1.0
bloom_soft_knee = 0.5
bloom_radius = 0.7
```

Quality here controls bloom independently of the overall rendering profile.
Medium, High and Ultra already enable HDR. On the Low profile, opt in to HDR
as well. The same settings work through profiles and runtime overrides.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = { hdr = true },
    bloom = { enabled = true, quality = "low", intensity = 0.2 },
}))
```

The debug panel's **Bloom** tab edits these properties. To open it at startup
set `start_feature = bloom` under `[drp_debug]`. In a game script you can also
send a command to the render script.

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set_control", id = "bloom.enabled", value = true,
})
```

| Property | Default | Effect |
| --- | --- | --- |
| `enabled` | `false` | Enables bloom when HDR is active. |
| `quality` | `high` | High starts at half resolution. Low starts at quarter resolution. |
| `intensity` | 0.15 | Linear multiplier from 0 to 2. Zero skips the effect and releases its targets. |
| `threshold` | 1 | Peak linear RGB value from 0 to 16. Zero admits the entire scene. |
| `soft_knee` | 0.5 | Width of the transition on either side of the threshold, expressed as a fraction from 0 to 1. Zero gives a hard cutoff. |
| `radius` | 0.7 | Blend from the finest level (0) toward the broadest level (1). |
| `tint_r`, `tint_g`, `tint_b` | 1 each | Independent linear RGB multipliers from 0 to 2, applied only to the glow. |

Use the `bloom.` prefix for property IDs and `bloom_` for project settings.
Profile values override project defaults. Runtime changes take effect at the
next frame boundary. Changing the sliders reuses the targets while active.

## Inspect the effect

- **Bloom highlights** (`bloom.prefilter`) shows what passed the threshold.
- **Bloom glow** (`bloom.result`) shows the reconstructed light before tint and intensity.

Both use a fixed zero-EV tone map. Press **F4** to return to the scene.
The debug views require active bloom. A disabled effect, missing HDR output,
an unavailable material or an allocation failure leaves ordinary presentation
intact. Check `drp.get_feature_diagnostics("bloom")` for `available`, `reason`,
the effective settings, first-level dimensions, `levels`, `passes` and
`target_bytes`.

## How it works

The first reduction combines 13 bilinear samples in overlapping groups.
Inverse-luminance weighting limits isolated hot pixels. The threshold operates
on scene-linear color before exposure. Further reductions average four taps.
Each reconstruction pass applies a normalized nine-tap tent filter and blends
with the matching finer level. Normalization keeps uniform highlights stable
as the level count changes.

The final HDR draw adds the glow, then applies exposure, the existing fitted
curve and sRGB conversion once. This keeps the GUI and debug overlay sharp.
The effect uses no additional full-resolution color target.

| Preset | Levels | Additional draws | 1920 × 1080 | 3840 × 2160 |
| --- | ---: | ---: | ---: | ---: |
| Low | 4 | 7 | 2.6 MiB | 10.4 MiB |
| High | 6 | 11 | 10.5 MiB | 42.2 MiB |

These are estimated RGBA16F color bytes, excluding driver alignment and the
existing HDR scene. Dimensions round up. The pyramid stops early at 1 × 1.

## Custom renderers

Register `drp.features.bloom.bloom` after HDR and any scene color resolve.
Include `drp_bloom_down`, `drp_bloom_up` and `drp_bloom_composite` from the
bundled renderers alongside `drp_hdr_tonemap`. The effect needs two fragment
samplers and filterable RGBA16F targets. It uses the existing native fullscreen
triangle and [post-processing pool](../../internal/README.md#temporary-post-processing-targets).
