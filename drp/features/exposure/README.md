# Auto exposure and eye adaptation

Enable **Exposure → Auto exposure** with HDR active. The camera meters the
scene, compensates for its brightness, and eases toward the new exposure as
the lighting changes. Auto exposure defaults to off in every profile.
Try the [Helios lighting cycle](../../../examples/post_effects/README.md#automatic-exposure)
or build Sponza with `--settings examples/sponza/exposure.settings`.

## Controls

These are the defaults with the effect switched on. Add the keys to the
existing `[drp]` section of `game.project`. The Low profile also needs HDR.

```ini
[drp]
exposure_enabled = 1
exposure_min_ev = -4
exposure_max_ev = 4
exposure_brighten_time = 1.0
exposure_darken_time = 0.25
exposure_center_weight = 0.5
```

| Property | Range | Meaning |
| --- | --- | --- |
| `enabled` | Boolean | Toggle automatic metering. Disabling releases the targets and restores manual exposure. |
| `min_ev` | −16 to 16 | Lowest automatic correction in stops. Lower it to handle brighter scenes. |
| `max_ev` | −16 to 16 | Highest automatic correction. Lower it to keep night scenes dark. At or below the minimum, exposure locks to the minimum. |
| `brighten_time` | 0 to 10 seconds | Time to cover half the remaining EV difference after entering shade. Zero is immediate. |
| `darken_time` | 0 to 10 seconds | Time to cover half the remaining EV difference after entering bright light. Zero is immediate. |
| `center_weight` | 0 to 1 | Blend from equal weighting across the frame to a smooth center-weighted meter. |

Profile settings use the `exposure` table. Changes through the public API apply
at the next frame boundary. Run this in the render context.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = { hdr = true, hdr_exposure = -0.5 },
    exposure = { enabled = true, max_ev = 2, brighten_time = 0.75 },
}))
assert(drp.set_feature_property("exposure.center_weight", 0.8))
```

**HDR → Exposure (EV)** is the manual setting when automatic exposure is off.
When it is on, this setting adds EV compensation after the automatic limits.
The combined value stays within ±16 stops. A compensation of +1 doubles the
linear light entering the tone mapper. The meter always sees the unmodified
scene, so compensation and bloom cannot feed back into the measurement.

## Camera cuts and debugging

The first valid frame starts at the metered target. A different camera
component, a skipped scene, or disabling and re-enabling HDR or the effect
also starts fresh. Resizing and editing unrelated settings keep the history.
If you teleport the same camera and want an immediate cut, send this from a
game script before the next render.

```lua
msg.post("@render:", "drp_reset_exposure")
```

Use F1 and select either view. Press F4 to return to the scene.

- **Exposure meter** (`exposure.meter`) shows the 64 × 64 log luminance grid
  before weighting. Middle gray is displayed at 50%, with eight stops of
  range on either side.
- **Exposure adaptation** (`exposure.history`) plots the automatic target in
  amber and the current correction in cyan. The center line is 0 EV. Each
  tick is one stop. Neither bar includes manual compensation.

`drp.get_feature_diagnostics("exposure")` reports the effective controls,
availability, reason, history validity, pass count and target bytes. History
validity means the current frame used the preceding camera sample. The live
EV values stay on the GPU and can be inspected in the adaptation view.

## Rendering

Register `drp.features.exposure.exposure` after HDR and any scene color
resolve, before bloom. Custom renderers need `drp_exposure_meter`,
`drp_exposure_reduce`, `drp_exposure_adapt` and `drp_exposure_composite`
from the bundled renderers. The feature needs filterable RGBA16F targets
and three fragment samplers. If setup fails, normal HDR presentation and
any available bloom continue with manual exposure.

1. Take 128 × 128 evenly spaced, bilinear samples of linear HDR color and
   compute log₂ luminance using Rec. 709 coefficients. Each 64 × 64 cell
   stores the average of four logs times its weight, plus the weight.
2. Reduce to 16 × 16, then 4 × 4. In the final 1 × 1 pass, divide the
   reduced sum by the reduced weight. Target EV is log₂(0.18) minus this
   weighted mean, clamped to the automatic limits.
3. Move toward the target by `1 - 2^(-dt / half_life)` of the remaining EV
   difference. Two persistent 1 × 1 textures alternate as input and output.
   Splitting EV across two half-float channels keeps small adjustments visible.
4. The HDR display pass adds optional bloom, applies the combined exposure,
   tone maps and converts to sRGB once. The UI is drawn afterward.

The four additional draws use **34,960 bytes** of RGBA16F color storage at
any resolution, excluding driver alignment. There is no full-size copy or
CPU readback. This is sampled log-average metering. Small details can fall
between samples, and large black borders or bright areas can influence the
average. Adjust the center weight or EV limits for those scenes.
