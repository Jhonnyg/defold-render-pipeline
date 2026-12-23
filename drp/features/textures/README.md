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

The optional [baker](PbrMips.java) stores custom mip levels in KTX2 source files.
Bob compiles them to the same runtime texture format as the ordinary PNGs.
This needs a Defold build with KTX2 import and authored mip support. It was
tested with the local 1.14.4 build. Use a matching JDK and an absolute path
to its Bob jar in `BOB`.

From the repository root, prepare Sponza in a **new directory** and build it.

```sh
python3 tools/prepare_pbr_mips.py --bob "$BOB" --output ../sponza-mips
cd ../sponza-mips
java -jar "$BOB" --settings examples/sponza/filtering.settings resolve build
```

You can also open the exported project in the editor. The [exporter](../../../tools/prepare_pbr_mips.py)
copies the project, writes KTX2 files beside the PNGs and updates the copied
model's texture bindings. It sets the PBR profile and 4× filtering when those
settings are absent. Re-export from the original project after editing a PNG.
Changing the live filtering mode only changes the sampler.

Use `--project PATH --model path/to/scene.model --cutoff 0.5` for another
project with a local DRP directory. The model path is project-relative.
The exporter processes explicit PNG bindings for normal maps and for base color
on the standard DRP mask materials. It leaves opaque and blended base colors,
packed material data and embedded glTF images alone. Repeated slots share
one generated file per image and use. An image shared by mask and blend slots
keeps its original PNG binding for blending.

For individual images or different cutoffs within one model, run the baker
directly and assign each output in the model's texture slot.

```sh
java -cp "$BOB" drp/features/textures/PbrMips.java mask leaves.png leaves.drp-mask.ktx2 0.5
java -cp "$BOB" drp/features/textures/PbrMips.java normal rock.png rock.drp-normal.ktx2
```

Use power-of-two 8-bit RGB or RGBA inputs. Masks need alpha. Both suffixes
match the bundled PBR profile anywhere in the project. In a custom profile,
enable mipmaps, keep straight alpha and avoid resampling to a different size.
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

**Normal maps** use linear RGB tangent-space XYZ. The baker averages decoded
unit vectors and normalizes each output texel. It keeps unnormalized sums for
the next reduction to avoid giving cancelled directions extra weight. A
near-zero result falls back to +Z. An optional alpha channel is averaged
independently. Level zero stays unchanged for both types of map.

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

The baker replaces 3 masks and 20 normal maps in the compiled Sponza model.
All 65 textures together still use 260 MiB of uncompressed image data.
On the compiled `sponza_01_base_color` mask, a 4×4 grid of bilinear samples
per texel at a 0.5 cutoff gave the following coverage.

| Level size | Standard | Baked |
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
