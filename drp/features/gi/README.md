# Static surface GI

Use a native Lightbaker `.surfacegi` bake with 128 links per patch. Build
with its generated `drp.settings` file and select the medium, high or ultra
profile. The settings select a generated collection, package the `.giz`
resource and set `drp.gi_path`. Keep the original collection for editing and
for builds without GI.

The default preset activates this feature only when the path is set. Use
`/drp/drp.render` and the DRP native bridge on a device with compute, storage
buffers and float targets. A load failure logs the bake path and reason.
Check the resource path and rebuild stale data in Lightbaker.

## Changing the light

Moving the live sun or a spotlight changes both direct light and one diffuse
bounce. The first directional light and first spotlight in the engine light
buffer have shadow maps. Other live lights contribute without shadow maps.
The geometry and the set of baked light groups stay fixed.

Adjust the three fixed groups together from a game script. Each message
replaces the previous override. Gains are clamped to 0–8 and omitted values
use the profile defaults.

```lua
msg.post("@render:", "gi_lighting", { base = 1, a = 0.5, b = 2 })
-- Restore all three defaults.
msg.post("@render:", "gi_lighting", {})
```

Set `drp.gi_enabled = 0` to compare the scene with diffuse bounce disabled.
This preserves the live shadows and the fixed direct lighting. The compute
passes still run to reconstruct that lighting. Use `drp.gi_strength` to scale
bounce and `drp.gi_filter = 1` to smooth neighboring patches. The default
surface lookup blends up to nine patches and falls back to interpolated
vertex lighting. Set `drp.gi_surface = 0` to inspect the vertex result.

The debug views `gi.direct`, `gi.indirect` and `gi.coverage` isolate the direct
light, bounce and vertex bindings. Scene debug views bypass post-processing.
Use the normal Scene view for comparisons with HDR and ambient occlusion.

## Limits

One static collection is supported. Use opaque or masked DRP materials or
conventional opaque glTF models. Moving and skinned receivers, transparent
GI, streaming and adaptive reconstruction are outside this version.

Use the original collection for a low-profile or compatibility build. The
generated collection omits lights that Lightbaker folded into the bake.
Switching to forward shading or failing to load the bake leaves those lights
out of the scene. The default renderer includes GI shader resources even
without a path. No GI buffers or shadow maps are allocated in that case.
