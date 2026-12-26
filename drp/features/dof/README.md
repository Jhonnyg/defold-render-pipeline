# Depth of field

The [Helios example](../../../examples/post_effects/README.md#depth-of-field)
puts a metal sphere between a foreground frame and small, bright lamps.
Press **1** or **2** to compare without and with depth of field (DoF),
**3–5** to switch focus and **6** for a continuous focus pull.
Toggle camera motion with **Space**. Use **F1 → DoF** to adjust the lens.

## Set up the lens

DoF defaults to off on every profile. Use a perspective camera with
[HDR](../hdr/README.md) enabled. In `game.project`, try the following
settings for an object three metres from the camera.

```ini
[drp]
dof_enabled = 1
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
```

| Runtime property | Default | Range and meaning |
| --- | --- | --- |
| `dof.enabled` | false | Switch the effect on or off. Maps to `post.dof` in a profile. |
| `dof.focus_distance` | 3 | 0.1–10,000 metres along the camera's forward axis. One world unit represents one metre. |
| `dof.aperture` | 2.8 | f/0.7–f/32. A smaller f-number increases defocus. Exposure stays independent. |
| `dof.sensor_width` | 36 | 8–70 mm. A wider sensor at a fixed field of view gives a longer focal length. |
| `dof.max_blur_radius` | 24 | 0–48 pixels at 1080p. Scales with viewport height up to 64 actual pixels. Zero bypasses DoF. |
| `dof.foreground` | true | Allow objects in front of the focus plane to blur and cover their surroundings. |
| `dof.background` | true | Allow objects behind the focus plane to blur. |

Use the property ID with its dot replaced by an underscore for project
settings. For a larger disc, move the focus plane closer, narrow the
camera's field of view or lower the f-number. Increasing the radius cap
alone only affects discs that already reach it.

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
   radii in each 2 × 2 footprint. Reduce these bounds into 16 × 16 screen
   tiles and expand them to include nearby discs that can overlap a tile.
2. Split the linear HDR scene into foreground and background with coverage
   weights. Filter both layers independently at half, quarter and eighth
   resolution. Each reduction averages all four inputs, including bright
   subpixel highlights. Focused color can fill gaps behind the near layer.
3. Gather the layers in concentric rings at half resolution. A source
   contributes according to its own radius. Blend between filtered levels
   as sample spacing changes. The sample layout stays fixed during focus
   pulls and camera moves. Regions with no blur skip the ring loop.
4. Recalculate focus using full-resolution depth and composite foreground
   coverage over the background. Preserve the sharp scene in focus.

In a custom pipeline, use the seven `drp_dof_*` material resources from
the stock renderer. Register `drp.features.dof.dof`. The graph schedules the lens
after exposure metering and before bloom. It reads the current
scene resolve or HDR color and publishes a new linear `pass.resolved_color`.
The original target stays intact. The UI is drawn after presentation.

## Debugging and cost

| View | What to check |
| --- | --- |
| `dof.coc` | Orange is near, blue is far, black is in focus. Both colors can occur in a mixed footprint. |
| `dof.tiles` | Conservative bounds after dilation. Black tiles need no blur. |
| `dof.near` | Foreground bokeh and coverage around silhouettes. |
| `dof.far` | Filtered background and estimated fill under foreground objects. |

This implementation uses 12 draws, five fragment samplers at peak and
about 33.0 MiB of pooled RGBA16F targets at 1920 × 1080, excluding the HDR
scene and depth attachment. Each active gather uses 91 taps at the default
1080p cap. Above a 40-pixel effective cap it adds rings, up to 217 taps
at 64 pixels. The two gathers reuse the same three temporary mip levels.
Turning off one field keeps the same target layout.

Check `drp.get_feature_diagnostics("dof")` for availability, the reason
for bypass, focal length in mm, controls, pass count and target bytes.
An unsupported depth texture, orthographic camera, invalid focus distance
at or inside the focal length, or failed allocation leaves the scene
available to the rest of the pipeline. GTAO is optional.

The High path uses spatial filtering only. It cannot reconstruct fully
hidden surfaces or stabilize a highlight missing from the source image.
Very small moving lights can still shimmer, and strong depth discontinuities
can show edge artifacts. Blended surfaces do not write depth and inherit
the depth behind them. Alpha-masked geometry writes its visible depth.
