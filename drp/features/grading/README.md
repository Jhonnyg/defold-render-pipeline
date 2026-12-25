# Color grading and LUTs

Use the **Grading** tab in the F1 panel to adjust the scene with live controls,
a color lookup table (LUT), or both. Grading needs HDR and defaults to off.
The [Helios and Sponza presets](../../../examples/post_effects/README.md#color-grading)
include an identity strip and two example looks.

## Start with the controls

In the existing `[drp]` section of `game.project`, try a slightly warmer image
with a little more contrast.

```ini
[drp]
grading_enabled = 1
grading_temperature = 0.15
grading_contrast = 1.05
```

Profiles use the `grading` table. To change it from a render script, use the
same runtime overrides as other features. Changes apply at the next frame.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = { hdr = true },
    grading = { enabled = true, temperature = 0.15, contrast = 1.05, shadows_b = 1.1 },
}))
assert(drp.set_feature_property("grading.saturation", 0.9))
```

| Panel | Property | Default | Range and effect |
| --- | --- | --- | --- |
| All | `enabled` | false | Switch the entire grade on or off. |
| All | `strength` | 1 | 0–1, blend the original display color with the complete grade. |
| All | `lut_strength` | 1 | 0–1, blend the LUT into the result of the other controls. |
| Basic | `temperature` | 0 | −1 to 1, cool blue to warm red. |
| Basic | `tint` | 0 | −1 to 1, green to magenta. |
| Basic | `contrast` | 1 | 0–2, per-channel power curve around 18% gray. Zero produces flat gray. |
| Basic | `saturation` | 1 | 0–2, grayscale through neutral to boosted saturation. |
| Filter | `filter_r`, `filter_g`, `filter_b` | 1 | 0–2, linear gains across the image. |
| Low | `shadows_r`, `shadows_g`, `shadows_b` | 1 | 0–2, gains strongest near black. |
| Mid | `midtones_r`, `midtones_g`, `midtones_b` | 1 | 0–2, gains strongest around 18% gray. |
| High | `highlights_r`, `highlights_g`, `highlights_b` | 1 | 0–2, gains fully applied at linear luminance 1 and above. |

Prefix each property with `grading_` for project settings or `grading.` for
runtime property IDs. Temperature and tint are relative white balance controls.
They preserve the luminance of a neutral surface before the color filter.
The three tonal weights blend smoothly and sum to one.

## Use a PNG strip

1. Copy the [identity PNG](../../../examples/post_effects/luts/identity.png)
   into your project. It contains a 32 × 32 × 32 color cube in a 1024 × 32 strip.
2. Apply the same global color adjustments to the strip that you applied to
   your reference screenshot. Export opaque RGB or RGBA PNG, retaining the
   original dimensions. Keep spatial effects such as grain, vignettes or
   sharpening out of this step.
3. Use a lossless texture profile with no resizing, channel remapping, or
   hardware sRGB decoding. The sampled values are already display sRGB.
   The shader reads mip level zero.
4. Reference the PNG through a normal Defold texture property in a game
   object script. Enable grading as above and keep the object loaded.

```lua
local drp = require("drp.drp")
go.property("look", resource.texture("/assets/looks/sunset.png"))

function init(self)
    drp.set_color_lut(self.look)
end

function final(self)
    drp.set_color_lut(nil)
end
```

`drp.set_color_lut(texture)` posts the selection to the renderer. Pass a texture
property or a loaded resource's compiled `.texturec` path. The most recent
selection takes precedence over `grading.lut` in the active profile and then
`drp.grading_lut` in the project. Passing nil restores those defaults. A path
alone does not package or load a texture. Keep a resource reference alive.
Use `grading.lut_strength = 0` to bypass a configured LUT while keeping the
other adjustments active.

### Layout and sampling

Use one horizontal strip of **N² × N** texels, with N at least 2. A 16³ strip
is 256 × 16, a 32³ strip is 1024 × 32 and a 64³ strip is 4096 × 64. Use a size
that fits the target device. In the source PNG, blue increases from the
leftmost tile to the rightmost. Within each tile, red increases left to
right and green increases **bottom to top**. The first tile's bottom-left
pixel is black in the identity strip. The last tile's top-right pixel is white.

The shader samples at texel centers, uses bilinear red/green interpolation
inside each tile and blends the two adjacent blue slices. Author the LUT as a
display-sRGB to display-sRGB transform. This path accepts texture strips.
Convert any `.cube` file to this layout in your color tool before import.

## Pipeline and fallback

HDR combines scene color and bloom, applies manual or automatic exposure,
then performs linear grading. The existing fitted tone curve and sRGB transfer
produce the display values used by the LUT. Overall strength blends the
graded and original display colors. Exposure metering, bloom extraction,
diagnostic views and GUI colors stay independent of the grade.

There are no additional draws or render targets. The active composite uses
four fragment samplers and two filtered texture reads for an active LUT.
The loaded texture uses its own storage. A 32³ RGBA8 strip uses 128 KiB at
level zero. Disabled, zero-strength and fully neutral grades reuse ordinary
HDR presentation. Invalid or unloaded LUTs leave the linear controls working.
Insufficient samplers or failed material submission preserve the previous
HDR, bloom and exposure path.

For a custom renderer, include `drp_grading_composite` from the stock renderer
and register `drp.features.grading.grading` after HDR, exposure and bloom.
`drp.get_feature_diagnostics("grading")` reports effective controls,
`available`, `reason`, `lut_size` (cube edge length) and `lut_reason`.
