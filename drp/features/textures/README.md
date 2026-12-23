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

Bob's standard mips do not preserve alpha-test coverage. At a cutoff of 0.5,
44% of the texels in `sponza_01_base_color.png` passed at 1024², 43% at 32²
and 31% at 8². Thin foliage can disappear at distance. Check masked assets
and normal maps before enabling this across a project. The profile uses
ordinary downsampling without mask coverage correction or normal-specific
filtering. See the [build check](../../../tests/README.md#checking-built-mipmaps)
and [earlier Sponza filtering measurements](../../../docs/SMAA_SPONZA.md).
