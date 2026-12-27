# Depth of field

The [Helios example](../../../examples/post_effects/README.md#depth-of-field)
puts a metal sphere between a foreground frame and small, bright lamps.
Press **1** or **2** to compare without and with depth of field (DoF),
**3–5** to switch focus and **6** for a continuous focus pull.
Press **7** for Low, **8** for High and **9** for Cinematic.
Switching keeps the same lens.
Toggle camera motion with **Space**. Use **F1 → DoF** to adjust the lens.

## Set up the lens

DoF defaults to off on every profile. Use a perspective camera with
[HDR](../hdr/README.md) enabled. In `game.project`, try the following
settings for an object three metres from the camera.

```ini
[drp]
dof_enabled = 1
dof_quality = high
dof_focus_distance = 3
dof_aperture = 1.8
```

In a render script, enable the effect with the profile switch `post.dof`
and use the `dof` table for the lens. Changes apply at the next frame.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = { hdr = true },
    post = { dof = true },
    dof = { focus_distance = 3, aperture = 1.8, sensor_width = 36 },
}))
assert(drp.set_feature_property("dof.focus_distance", 2.5))
assert(drp.set_feature_property("dof.quality", "low"))
```

| Runtime property | Default | Range and meaning |
| --- | --- | --- |
| `dof.enabled` | false | Switch the effect on or off. Maps to `post.dof` in a profile. |
| `dof.quality` | `"high"` | `"low"` for soft blur, `"high"` for disc bokeh or `"cinematic"` for temporally stabilized discs. |
| `dof.focus_distance` | 3 | 0.1–10,000 metres along the camera's forward axis. One world unit represents one metre. |
| `dof.aperture` | 2.8 | f/0.7–f/32. A smaller f-number increases defocus. Exposure stays independent. |
| `dof.sensor_width` | 36 | 8–70 mm. A wider sensor at a fixed field of view gives a longer focal length. |
| `dof.max_blur_radius` | 24 | 0–48 pixels at 1080p. Scales with viewport height up to 64 actual pixels. Zero bypasses DoF. |
| `dof.foreground` | true | Allow objects in front of the focus plane to blur and cover their surroundings. |
| `dof.background` | true | Allow objects behind the focus plane to blur. |
| `dof.motion_vectors` | true | Let Cinematic use shared model motion when available. Set in code or in the project. |

Use the property ID with its dot replaced by an underscore for project
settings. For a larger disc, move the focus plane closer, narrow the
camera's field of view or lower the f-number. Increasing the radius cap
alone only affects discs that already reach it.

## Choosing a tier

| At 1920 × 1080 with a 24 px cap | Low | High | Cinematic |
| --- | --- | --- | --- |
| Blur | Two Gaussian passes per field | Disc gather | Disc gather plus history |
| Maximum spatial color samples per texel per field | 7 per axis | 91 | 91 |
| Peak fragment samplers | 4 | 5 | 5 |
| Draws with both fields / background only | 10 / 7 | 12 / 8 | 15 / 10 |
| Targets with both fields / background only | 20.9 / 19.9 MiB | 33.0 / 29.0 MiB | 56.7 / 44.9 MiB |

Choose Low for a soft focus effect when GPU time or memory is limited.
Choose High for large, round highlights, narrow foreground details and
strong depth changes. Low can soften thin edges and spread a bright
object into its neighbors. The tier is independent of the pipeline
profile. All tiers require HDR. The memory figures exclude scene color,
depth and shared model motion.

## Cinematic stabilization

Choose Cinematic to reduce flicker in small defocused highlights during
camera motion. It uses High's spatial samples, then filters the foreground
and background separately before the full-resolution composite. TAA is
optional. Each field keeps its HDR color and coverage at half resolution.
Two alternating sets of targets also store the nearest and farthest
depths and both blur radii in each 2 × 2 footprint.

The previous camera transform maps the current sample to the previous
frame. The [model motion pass](../aa/README.md#motion-vectors) overrides
that mapping on matching surfaces when supported. On stock Defold,
camera reprojection works without model history. Independently moving
objects can leave trails in this mode. On an engine with model history,
skinned receivers tagged `drp_gi_receiver_skinned` use the previous
bone pose even with TAA off.

Each field rejects out-of-frame samples, depth changes and large blur
changes. It clamps history to the current 3 × 3 neighborhood and reduces
the weight when a color channel or the coverage changes. The color check
accounts for partial coverage so even a thin highlight can reject stale
history. Fast motion also reduces the weight. [Test both kinds of
motion in Helios](../../../docs/DOF_PROFILING.md#moving-objects-and-reflections).

History weight builds over eight frames and tops out at 87.5%. Smooth
focus pulls retain valid history. Abrupt lens changes, camera cuts,
profile changes, a skipped frame, pauses over 250 ms and viewport changes
start fresh.

For a scripted cut, call `drp.reset_dof_history()` before `begin_frame`
or send `msg.post("@render:", "drp_reset_dof_history")` from game code.
This leaves the AA history alone. If the history targets or materials
are unavailable, the spatial High result still feeds the composite.

## How it works

The horizontal projection scale and sensor width determine focal length
`f = projection.m00 × sensorWidth / 2`. For focus distance `s`, positive
view depth `z`, f-number `N` and viewport width `w`, the thin-lens model
gives the following signed circle of confusion (CoC) radius in pixels.
All physical lengths in the formula use metres.

```text
radius = w × f² / (2 × sensorWidth × N × (s − f)) × (1 − s / z)
```

1. Read the current HDR depth texture. Compute the largest near and far
   radii in each 2 × 2 (High) or 4 × 4 (Low) footprint. Reduce these bounds
   into 16 × 16 screen tiles and expand them to include nearby discs.
   The same tile textures retain the smallest radius for each field.
2. Split the linear HDR scene into foreground and background with coverage
   weights. Average every input in the footprint, including bright subpixel
   highlights. Focused color can fill gaps behind the near layer.
3. **Low** filters each quarter-resolution layer horizontally and vertically.
   The near layer uses the expanded tile bounds to spread across silhouettes.
   The far layer smooths the radius across depth steps to avoid stripes in
   bright highlights. Bilinear taps combine adjacent weights.

   **High** starts at half resolution and builds quarter and eighth resolution
   levels only when the radius cap requires them. It gathers the layers in
   concentric rings at half resolution. Each source contributes according to
   its own radius. The shader blends levels as sample spacing changes.
   The sample layout stays fixed during focus pulls and camera moves.
   Regions with no blur skip the ring loop.
   When even the smallest source disc covers the footprint, the shader
   uses a single weight per ring. At depth edges it still checks each
   source and skips color reads for samples that cannot contribute.
4. Recalculate focus using full-resolution depth and composite foreground
   coverage over the background. Preserve the sharp scene in focus.

In a custom pipeline, use all ten `drp_dof_*` material resources from
the stock renderer. Register `drp.features.dof.dof`. The graph schedules
the lens after exposure metering and before bloom. It reads the current
scene resolve or HDR color and publishes a new linear `pass.resolved_color`.
The original target stays intact. The UI is drawn after presentation.

## Debugging and cost

| View | What to check |
| --- | --- |
| `dof.coc` | Orange is near, blue is far, black is in focus. Both colors can occur in a mixed footprint. |
| `dof.tiles` | Conservative bounds after dilation. Black tiles need no blur. |
| `dof.near` | Foreground bokeh and coverage around silhouettes. Available when foreground blur is enabled. |
| `dof.far` | Filtered background and estimated fill under foreground objects. |

Low uses the same ten draws across all nonzero radius caps with both
fields active. It reuses two quarter-resolution temporary targets between
fields. Each axis uses at most `1 + 2 × ceil(radiusCap / 8)` color taps
for the effective radius cap in screen pixels. The loop exits early for
smaller local radii.

On High at the default 1080p limit of 24 pixels, each active gather has
91 sample positions. Above a
40-pixel effective cap it adds rings, up to 217 taps at 64 pixels. The
sample spacing determines which levels of the color pyramid can contribute.
Changing focus or aperture leaves the levels and sample pattern unchanged.

| Effective radius cap in screen pixels | Pyramid levels | Both fields | Background only |
| --- | --- | --- | --- |
| Up to 10 | Half | 8 draws | 6 draws |
| Above 10 through 20 | Half and quarter | 10 draws | 7 draws |
| Above 20 | Half, quarter and eighth | 12 draws | 8 draws |

A zero cap or disabling both fields bypasses the effect. The near and far
passes reuse the same temporary storage. With foreground blur disabled the
graph omits the near passes and their output target. With background blur
disabled the far passes still supply focused color behind foreground edges.

Check `drp.get_feature_diagnostics("dof")` for availability, the reason
for bypass, focal length in mm, controls, pass count and target bytes.
On an active frame, Low reports `axis_taps` for the maximum color samples
per axis. High and Cinematic report `gather_taps` and `pyramid_levels`
per field. Check `temporal`, `temporal_reason`, `history_samples`,
`history_bytes` and `motion_vectors` for the actual stabilization mode.
See the [Helios GPU timings](../../../docs/DOF_PROFILING.md).
An unsupported depth texture, orthographic camera, invalid focus distance
at or inside the focal length, or failed allocation leaves the scene
available to the rest of the pipeline. GTAO is optional.

Low and High use spatial filtering only. Even Cinematic cannot reconstruct
fully hidden surfaces or recover a highlight missing from the source image.
Very small moving lights can still shimmer, and strong depth discontinuities
can show edge artifacts. Blended surfaces inherit depth and
motion from the opaque scene behind them. A pane cannot have a separate
focus distance. With TAA on, a thin edge can take several frames to
settle after moving glass stops. [See the animation and glass checks](../../../docs/DOF_PROFILING.md#skinned-animation-and-glass).
Alpha-masked geometry writes its visible depth.
