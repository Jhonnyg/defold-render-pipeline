# SMAA 1x

SMAA smooths edges in a single frame. Try the [bridge scene](../../../examples/antialiasing/README.md)
to compare sloped lines, small silhouettes and thin geometry while stationary or in motion.
Subpixel detail that disappears between samples can still shimmer during a pan.
See the [Sponza GPU timings and frame comparisons](../../../docs/SMAA_SPONZA.md)
for measured costs at 1080p and 4K.

## Enable it

All bundled renderers include AA. It defaults to `off`. Rebuild the native
extension when upgrading so the render script can upload the lookup tables.

Use the AA tab in the debug panel or set a profile override in the render
script after pipeline initialization.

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

Use `aa.method` to select `off` or `smaa` and `aa.quality` to select a preset.
Quality changes reuse the existing render targets.

| Preset | Luma threshold | Axial search steps | Diagonal search steps |
| --- | ---: | ---: | ---: |
| `high` (default) | 0.10 | 16 | 8 |
| `ultra` | 0.05 | 32 | 16 |

## Integration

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

Three full-resolution RGBA8 targets cost 12 bytes per pixel. LDR also needs
a depth attachment. Disabling AA releases these targets. A 50 KiB lookup
texture is cached from first use until shutdown. If the bridge is outdated,
submission fails or the targets cannot be allocated, DRP keeps its original
scene output. Check the AA diagnostics for the reason.

## Source and lookup data

The shaders and tables are adapted from [SMAA by Jimenez et al.](https://github.com/iryoku/smaa/tree/71c806a838bdd7d517df19192a20f0c61b3ca29d)
under the [MIT license](LICENSE.txt). The lookup resource stores the first
80 rows of AreaTex in RG and SearchTex in B. Lossless packing keeps texture
profiles, compression and color conversion from changing the weights.
To refresh the embedded bytes from that checkout, run
`python3 tools/generate_smaa_lookup.py /path/to/smaa/Textures` from the repository
root. Add `--check` to compare the decoded data without writing.
