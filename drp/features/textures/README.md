# Mipmaps and anisotropic filtering

Start with **4×** for textured 3D surfaces. Mipmaps reduce shimmer as patterns
shrink in the distance. Anisotropic filtering keeps more detail when looking
along a floor or wall. [SMAA](../aa/README.md) runs later and can be used
independently. Existing projects keep their material settings by default.

## Try it in Sponza

Build from the project root using the [filtering settings](../../../examples/sponza/filtering.settings).

```sh
java -jar "$BOB" --settings examples/sponza/filtering.settings resolve build
```

The scene starts with SMAA High and 4× filtering. Click **Textures → Filtering**
to cycle through the modes. Click **R** to return to the project's choice.
Use **F1** to hide the panel, drag outside it to look around and use **WASD**
to move. Watch the floor seams and the gold stitching on the banners as you
strafe. Keep the camera still to compare sharpness.

## Foliage and normal maps

Until [Defold #14164](https://github.com/defold/defold/issues/14164) lands,
use Bob or the editor from [`feature-texture-mipmap-filtering`](https://github.com/defold/defold/tree/feature-texture-mipmap-filtering)
for the [surface profile](surfaces.texture_profiles). The tested revision is
[`0184cd397e`](https://github.com/defold/defold/commit/0184cd397e79fde677cfaa0e32b8f369c8b2155c).
Only the texture build needs the new filters. SMAA and the runtime samplers
use the existing DRP native extension.

Set `DEFOLD` to the checkout where you [built Bob](https://github.com/defold/defold/blob/0184cd397e79fde677cfaa0e32b8f369c8b2155c/com.dynamo.cr/README.md).
From the DRP root, use the [combined Sponza preset](../../../examples/sponza/surfaces.settings)
on its own. Keep your usual platform and native build options.

```sh
BOB="$DEFOLD/com.dynamo.cr/com.dynamo.cr.bob/dist/bob.jar"
java -jar "$BOB" --settings examples/sponza/surfaces.settings resolve build
```

If the native build server lacks the branch SDK, pass `--defoldsdk` with
the SDK revision from your working DRP build. This selects the SDK for the
native extension while the local Bob jar builds textures. Once your regular
Bob and editor include these fields, use them with the same settings file.

The demo opens on the **AA** tab. Use **Quality** for High and Ultra, and
**Method** to turn SMAA off. Then keep AA fixed and change **Textures → Filtering** to
compare the floor and banners. Bob processes the original PNGs before
compression. Editing an image and rebuilding updates its mip chain without
changing the model bindings.

For another project, set **Graphics → Texture Profiles** to
`/drp/features/textures/surfaces.texture_profiles` and place images under
`/assets/pbr/`. The profile matches files in subfolders too.

| Filename | Filter |
| --- | --- |
| `*_normal.png` | Average tangent-space XYZ directions, then normalize. Alpha stays independent. |
| `*_cutout.png` | Average sRGB in linear light with alpha weighting. Preserve coverage at 0.5. |
| `*_base_color.png` | Filter sRGB in linear light without adjusting coverage. |
| Other surface maps | Use standard mipmaps for packed material data. |

Sponza has three cutouts named like regular base colors. Explicit path rules
select them. Defold picks the first matching rule, so put specific paths
before broad ones. A shared source has one profile per platform. Give cutout
and blended uses separate source paths if they need different filtering.
Lossy compression can change coverage and normal lengths. Check the target
format on device.

**Foliage** uses the fraction of base texels at or above the cutoff as its
target. Supply the effective texture-space cutoff used for drawing. For
example, a material cutoff of 0.4 with constant opacity 0.8 needs a texture
cutoff of 0.5. Varying vertex opacity cannot be represented by one cutoff.
Each mip scales alpha independently. A small adjustment on coarse levels
improves bilinear coverage under repeat wrapping while preserving each
texel's pass or fail result. Color is averaged in linear light with alpha
weighting, then stored as straight sRGB.

**Normal maps** use linear RGB tangent-space XYZ. Defold averages decoded
unit vectors and normalizes each output texel. It keeps unnormalized sums for
the next reduction to avoid giving cancelled directions extra weight. A
near-zero result falls back to +Z. An optional alpha channel is averaged
independently. The Sponza preset leaves level zero unchanged.

## Enable it in another project

Both settings below matter. Bob generates mip levels at build time. The
renderer selects how to sample them at the next frame boundary.

```ini
[graphics]
texture_profiles = /drp/features/textures/pbr.texture_profiles

[drp]
texture_filtering = 4x
```

Put external surface images under `/assets/pbr/` and rebuild. The supplied
[profile](pbr.texture_profiles) also covers `/examples/sponza/textures/`.
It keeps straight alpha for glTF, leaves HDR files at RGBA32F and leaves
ordinary UI and sprite assets outside those folders on the default profile.
If you already use custom texture profiles, merge the PBR rule before the
catch-all and keep your platform compression choices. Match the actual paths
of images referenced by your models. Avoid sharing these rules with UI atlases.

| `textures.filtering` | Minification on DRP surface materials |
| --- | --- |
| `material` (default) | Each material's original settings. Some GI materials already request mipmaps. |
| `bilinear` | Sample the base level only. Useful as a comparison. |
| `trilinear` | Filter within and between adjacent mip levels. |
| `2x`, `4x`, `8x`, `16x` | Trilinear filtering with up to the requested anisotropy, subject to hardware and backend support. |

Switching modes cannot add or free mip levels. The texture profile controls
that cost. A sampler request alone cannot smooth an image that lacks mips.

## Runtime controls

In the render script, queue a change after pipeline initialization.

```lua
local drp = require("drp.drp")
assert(drp.set_feature_property("textures.filtering", "4x"))
-- To return to the active profile and project settings
-- assert(drp.clear_runtime_overrides("textures"))
```

From a game script in a separate Lua state, send the same change to the renderer.

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set_control", id = "textures.filtering", value = "4x",
})
```

The feature uses Defold's `material.get_samplers` and `material.set_samplers`.
It changes only minification and anisotropy on base color, metallic-roughness,
normal, occlusion and emissive maps. Color and alpha-tested depth passes change
together before rendering. Shadow maps, pose data, screen-space textures,
wrapping and magnification keep their own settings. The bundled renderers
retain their surface materials so models spawned later inherit the same policy.
Unchanged frames issue no sampler calls.

Use `drp.get_feature_diagnostics("textures")` after a frame to inspect the
mode, sampler count and configured profile path. Missing sampler APIs leave
material defaults active and report a reason. The overlay warns about the
built-in profile. Custom profiles need a build check to confirm mip levels.

## Cost and limits

In the Sponza example, Bob generated full chains for 65 textures. Uncompressed
image data grew from **195 MiB to 260 MiB**. Actual GPU allocation and archive
size depend on format, compression and backend. Larger anisotropy limits can
increase sampling cost without changing the size of the mip chains.

The surface profile filters 3 masks and 20 normal maps in Sponza.
All 65 textures together still use 260 MiB of uncompressed image data.
On the compiled `sponza_01_base_color` mask, a 4×4 grid of bilinear samples
per texel at a 0.5 cutoff gave the following coverage.

| Level size | Standard | Surface profile |
| --- | ---: | ---: |
| 1024² | 43.97% | 43.97% |
| 32² | 41.30% | 44.01% |
| 8² | 27.54% | 43.95% |
| 4² | 14.06% | 44.14% |

These are UV-space samples. Actual screen coverage varies with angle,
trilinear interpolation and anisotropy. A 1×1 level can only pass or fail
as a whole. Coverage preservation cannot restore individual leaf shapes.
The mean decoded normal length at 32² rose from 0.969 to 1.000 across
the 20 maps. This does not address specular aliasing from normal variance.
See the [build checks](../../../tests/README.md#checking-built-mipmaps)
and [earlier Sponza filtering measurements](../../../docs/SMAA_SPONZA.md).
