# Vignette, film grain and dithering

Open **F1 → Film** in the [Helios or Sponza example](../../../examples/post_effects/README.md#film-effects).
Use **3** to turn all three effects off, **4** for vignette, **5** for grain,
**6** for dithering and **R** to combine them. The examples exaggerate the
vignette and grain to make comparisons easier.

All three switches default to off. They work independently and require
[HDR](../hdr/README.md), enabled by default on Medium, High and Ultra.
For subtle banding in dark skies, try dithering alone first. Inspect the
image at native resolution because scaling can hide the pattern.

## Enable effects

To turn on just the vignette and dithering, set these keys in `game.project`.

```ini
[drp]
film_vignette_enabled = 1
film_vignette_intensity = 0.25
film_dither_enabled = 1
```

In a profile, use the `film` settings table. In a render script, overrides
apply at the next frame boundary.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = { hdr = true },
    film = { grain_enabled = true, grain_intensity = 0.15, dither_enabled = true },
}))
assert(drp.set_feature_property("film.grain_animated", false))
```

Prefix each key below with `film_` for project settings or `film.` for
runtime property IDs.

| Property | Default | Effect |
| --- | --- | --- |
| `vignette_enabled` | false | Darken the edges of the image. |
| `vignette_intensity` | 0.4 | 0–1, maximum darkening. At 1 the outer edge fades to black. |
| `vignette_radius` | 0.3 | 0–0.99, clear radius as a fraction of the distance from the screen center to a corner. |
| `vignette_softness` | 1 | 0 gives a hard edge. At 1 the transition spans the full remaining distance to a corner. |
| `vignette_roundness` | 0 | 0 follows the viewport shape. At 1 the contours form circles in screen pixels. |
| `center_x`, `center_y` | 0.5 | 0–1, center in normalized scene texture coordinates. |
| `grain_enabled` | false | Add monochrome grain. |
| `grain_intensity` | 0.2 | 0–1, strength of the grain. |
| `grain_size` | 1 | 1–4, spacing in output pixels. Fractional sizes work. |
| `grain_response` | 1 | 0 gives uniform grain. At 1 it peaks in midtones and fades to zero at black and white. |
| `grain_animated` | true | Advance the pattern at 24 frames per second of render time. Switch off for a fixed pattern. |
| `dither_enabled` | false | Reduce banding when writing to an 8-bit display buffer. |
| `dither_strength` | 1 | 0–1, up to half an 8-bit level in either direction before rounding. |

## Rendering and cost

The final HDR draw applies vignette, grain and then dithering to display
sRGB after tone mapping and any [grading and LUT](../grading/README.md).
Exposure metering and bloom use the original linear scene. The GUI is
drawn afterward. Dithering stays fixed in pixel space even when grain
animates. It uses the same offset for all three channels to keep grays neutral.
It can soften quantization at the output, but cannot recover detail lost
earlier in a source image or LUT.

Film adds shader arithmetic to that draw, with no extra render targets,
texture reads or draw calls. One-pixel grain uses one procedural sample.
Larger sizes blend four samples. Both stock presets register
`drp.features.film.film` last. Custom feature lists should put it after HDR
and any exposure, bloom and grading features.

`drp.get_feature_diagnostics("film")` reports the effective settings,
`available` and `reason`. Turning HDR off, losing the scene camera or
entering a view that bypasses HDR leaves film settings intact. The effects
resume when normal HDR presentation returns.
