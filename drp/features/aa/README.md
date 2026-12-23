# Anti-aliasing

SMAA smooths edges in a single frame. Try the [bridge scene](../../../examples/antialiasing/README.md)
to compare sloped lines, small silhouettes and thin geometry while stationary or in motion.
Subpixel detail that disappears between samples can still shimmer during a pan.
See the [Sponza GPU timings and frame comparisons](../../../docs/SMAA_SPONZA.md)
for measured costs at 1080p and 4K.

TAA combines samples across frames. Use it for static geometry and camera
motion, especially when fine detail flickers in motion. Prefer SMAA 1x for
independently moving, skinned or transparent objects if TAA leaves trails.

## Enable it

All bundled renderers include AA. It defaults to `off`. Rebuild the native
extension when upgrading so the render script can upload the lookup tables.

To enable SMAA at startup, add these settings to the existing `[drp]` section
of `game.project`. The bridge example selects High explicitly so its controls
always start in the same state.

```ini
[drp]
aa_method = smaa
aa_quality = high
```

For a single run, pass `--config=drp.aa_method=smaa` or
`--config=drp.aa_method=taa` to the engine.
The project settings supply defaults. Explicit profile values take precedence,
followed by runtime overrides. Resetting the **AA** tab removes those overrides.
To change the mode from the render script after pipeline initialization, use
the following call.

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    antialiasing = { method = "smaa", quality = "high" },
}))
```

In a game script with its own Lua state, send the change to the render script.

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set_control", id = "aa.method", value = "smaa",
})
```

Use `aa.method` to select `off`, `smaa` or `taa` and `aa.quality` to select
a preset. Quality changes reuse targets and reset temporal accumulation.

## Temporal anti-aliasing

Set `aa_method = taa` in the same section or press **6** (High) or **7**
(Ultra) on the bridge. High cycles through eight centered Halton offsets.
Ultra uses sixteen and gives history more weight during camera motion.
Both accumulate one new sample per frame. The camera component itself
stays unchanged. Only the scene projection, culling and clustered lighting
use the jitter. The GUI draws after the resolve.

The resolve reprojects each sample with scene depth and the previous camera
transform. It rejects offscreen history, checks depth during camera motion and
clips old colors to a 3×3 neighborhood in YCoCg. A large local brightness
change reduces history weight. Independently animated surfaces have no
motion vectors, so their previous position is only an estimate. Transparent
surfaces also share the depth of the opaque geometry behind them.

History resets after a camera switch, large view change, projection change,
viewport resize, profile transition, missed frame or a pause over 250 ms.
Call `drp.reset_aa_history()` before `begin_frame` in the render script for an
explicit cut. From a game script send `msg.post("@render:", "drp_reset_aa_history")`.

Two RGBA16F targets alternate between reading and writing. RGB holds scene
color and alpha holds positive view depth. HDR tone maps the result once.
LDR uses a separate RGBA8 scene and sampled depth, then presents with the
current scene alpha. At 1080p the estimated extra cost is 31.6 MiB for HDR
or 47.5 MiB for LDR. TAA needs three samplers, floating-point targets,
sampleable depth and a positive camera depth range. If unavailable, DRP tries
SMAA before drawing the scene. Check `fallback_reason` in AA diagnostics.

Custom renderers need `drp_taa_resolve` and `drp_taa_present` alongside the
SMAA materials. Register AA after HDR. Existing custom destinations bypass AA.

## SMAA 1x presets

| Preset | Luma threshold | Axial search steps | Diagonal search steps |
| --- | ---: | ---: | ---: |
| `high` (default) | 0.10 | 16 | 8 |
| `ultra` | 0.05 | 32 | 16 |

## SMAA integration

For custom presets, register `drp.features.aa.aa` after HDR and keep the three
`drp_smaa_*` material resources in your renderer. The feature runs after
transparent draws and before debug views and the GUI. HDR tone maps once into
the AA color target. With LDR the scene writes directly to it.

1. `edges.fp` detects luma changes in display-encoded color and rejects weak
   edges near stronger ones. The `aa.edges` view shows X in red and Y in green.
2. `weights.fp` searches for diagonal and axial patterns, samples the area
   and search tables and attenuates blending near corners. The `aa.weights`
   view shows horizontal and vertical blend weights at twice their intensity.
3. `blend.fp` chooses the stronger axis, mixes colors in linear light and
   writes display-encoded color to the backbuffer. It preserves center alpha.

## SMAA cost and fallback

The **AA** tab reports physical resolution and estimated target memory.
Three full-resolution RGBA8 targets cost 12 bytes per pixel. LDR also needs
a depth attachment, estimated at four bytes per pixel. These numbers exclude
backend padding and the existing HDR scene target.

| Resolution | With HDR | With LDR |
| --- | ---: | ---: |
| 1920 × 1080 | 23.7 MiB | 31.6 MiB |
| 3840 × 2160 | 94.9 MiB | 126.6 MiB |

Disabling AA releases the targets. A 50 KiB lookup texture stays cached
from first use until shutdown. SMAA needs the native lookup bridge, zlib
for the initial upload, and two textures and samplers per stage. When these
are unavailable, submission fails or target allocation fails, the original
scene output stays in place. Custom LDR targets and existing HDR display
destinations also bypass SMAA.

After rendering, check `drp.get_feature_diagnostics("aa")` in the render
script. `enabled` reflects the request and `available` indicates whether
the current frame ran all three passes. See the [API](../../../docs/API.md#anti-aliasing)
for the full record.

## Source and lookup data

The shaders and tables are adapted from [SMAA by Jimenez et al.](https://github.com/iryoku/smaa/tree/71c806a838bdd7d517df19192a20f0c61b3ca29d)
under the [MIT license](LICENSE.txt). The lookup resource stores the first
80 rows of AreaTex in RG and SearchTex in B. Lossless packing keeps texture
profiles, compression and color conversion from changing the weights.
To refresh the embedded bytes from that checkout, run
`python3 tools/generate_smaa_lookup.py /path/to/smaa/Textures` from the repository
root. Add `--check` to compare the decoded data without writing.
