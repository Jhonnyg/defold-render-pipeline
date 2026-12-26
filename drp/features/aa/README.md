# Anti-aliasing

SMAA smooths edges in a single frame. Try the [bridge scene](../../../examples/antialiasing/README.md)
to compare sloped lines, small silhouettes and thin geometry while stationary or in motion.
Subpixel detail that disappears between samples can still shimmer during a pan.
See the [Sponza GPU timings and frame comparisons](../../../docs/SMAA_SPONZA.md)
for measured costs at 1080p and 4K.

TAA combines samples across frames. It tracks camera motion and can also
follow moving models and animated skeletons with [motion vectors](#motion-vectors).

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
stays unchanged. Scene draws, culling, the motion pass and clustered lighting
share the jittered projection. The GUI draws after the resolve.

The resolve uses **velocity dilation** to follow thin foreground edges. High
chooses the nearest scene depth from the center and its four axial neighbors.
Ultra includes the four diagonals. Equal depths favor the center. The selected
sample supplies the motion vector if it matches visible geometry. Otherwise
the resolve reconstructs camera motion at that depth. Only the velocity
spreads. The current color and the depth written to history stay at the center.
This runs inside the existing resolve with no additional render targets or passes.

The resolve rejects offscreen history and checks the previous depth against
the center and the nearest surface. When only the foreground matches,
its weight drops as motion exceeds one pixel per frame. A closer object
that has moved away can leave a stationary background
behind it. The resolve rejects that old object even when the background has
zero velocity. For nearly stationary pixels with a possible depth conflict,
High also checks the corners before rejecting history so jitter on a diagonal
edge can still converge. Both presets clip old colors to a 3×3 neighborhood
in YCoCg and reduce history weight on large brightness changes.

History resets after a camera switch, large view change, projection change,
viewport resize, profile transition, missed frame or a pause over 250 ms.
Call `drp.reset_aa_history()` before `begin_frame` in the render script for an
explicit cut. From a game script send `msg.post("@render:", "drp_reset_aa_history")`.

Two RGBA16F targets alternate between reading and writing. RGB holds scene
color and alpha holds positive view depth. HDR tone maps the result once.
LDR uses a separate RGBA8 scene and sampled depth, then presents with the
current scene alpha. Camera-only TAA at 1080p adds an estimated 31.6 MiB for HDR
or 47.5 MiB for LDR. TAA needs three samplers, floating-point targets,
sampleable depth and a positive camera depth range. If unavailable, DRP tries
SMAA before drawing the scene. Check `fallback_reason` in AA diagnostics.

Custom renderers need `drp_taa_resolve` and `drp_taa_present` alongside the
SMAA materials. Existing custom destinations bypass AA.

## Motion vectors

Until Defold merges model history, build the runtime and native extension
against the matching `feature-motion-vectors` engine and SDK. The extension
reports `features.model_history` when the SDK advertises
`DM_MODEL_HAS_PREVIOUS_TRANSFORMS`. Existing engines retain camera-only TAA.
No per-object scripts, registration or asset conversion are needed.

With TAA active, model motion defaults to on. Set `aa_motion_vectors = 0`
under `[drp]` or turn off **AA → Model motion** to stop using it for AA.
[Motion blur](../motion_blur/README.md) can still request the same pass.
The shared model path adds one geometry pass, a fourth resolve sampler and
an RGBA16F target with
depth, about 23.7 MiB more at 1080p. Total estimated AA target storage at
1080p is 55.4 MiB in HDR or 71.2 MiB in LDR. This excludes the engine's
per-mesh history and the extra pose texture for animated models. If allocation
or submission fails, TAA continues with camera motion. Inspect
`motion_vectors` and `motion_reason` in the AA diagnostics.

The pass covers the stock `model`, `drp_cluster_opaque`, `drp_cluster_moving`, `drp_cluster_mask`
and `drp_gi_receiver_skinned` tags. It repeats sidedness and alpha testing,
then compares the result with visible scene depth. Local, non-instanced
override materials read `mtx_world_previous` and `model_history_valid`.
Skinned receivers also use `animation_data_previous` and
`pose_matrix_cache_previous`. First draws and gaps reject history.
TAA alone uses the underlying surface for transparent draws. Morph targets
and custom vertex displacement have no previous deformation data.

Both clip positions use the unjittered projection. The buffer stores
current UV minus previous UV in RG, previous view depth in B and current
view depth in A. Zero A indicates background and negative B invalidates
history. The **Motion vectors** view (`aa.motion`) shows rightward motion in
red, leftward in cyan, upward in green and downward in magenta. Stationary
surfaces are black, including during subpixel jitter. **Dilated motion**
(`aa.motion_dilated`) samples the same buffer at the nearest scene depth for
the selected quality. It shows model vectors before history rejection. Both
views need model motion. Camera-only TAA still uses depth dilation.

When [transparent motion blur](../motion_blur/README.md#transparent-surfaces)
is active, the same pass can store a blended fragment. Negative A marks its
negated depth. B stores opacity, with negative B still indicating invalid
motion. TAA never treats opacity as depth. It rejects history for moving
blended pixels above 0.75 pixels per frame and uses camera reprojection
for slower ones.

Custom renderers supporting this pass must also include `drp_taa_motion`,
`drp_taa_motion_mask`, `drp_taa_motion_skinned` and `drp_taa_resolve_motion`
from the bundled renderers. Otherwise disable model motion.

## SMAA 1x presets

| Preset | Luma threshold | Axial search steps | Diagonal search steps |
| --- | ---: | ---: | ---: |
| `high` (default) | 0.10 | 16 | 8 |
| `ultra` | 0.05 | 32 | 16 |

## SMAA integration

For custom presets, register `drp.features.aa.aa` and keep the three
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
