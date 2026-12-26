# Lighting updates

Start with the three [GI profiles](README.md#choosing-a-gi-profile).
The following settings are for projects that need control over when the
renderer recomputes lighting. Set them in the `[drp]` section of
`game.project` and restart the game.

## Reusing surface lighting

All profiles default to `gi_updates = auto`. To measure the cost of a
complete solve, use `gi_updates = always`. Both use the same 128 links
and the same diffuse shader for every bounce.

In `auto`, the GPU compares the active native lights with the last frame
before evaluating surface lighting. Changes to a light, fixed group, sky,
registered proxy or solver setting refresh the whole graph in the same
frame. The first frame always solves. On unchanged frames the compute
passes still dispatch, but skip source lighting, bounce propagation, proxy
lighting and probe relighting. Patch history continues to settle. Shadow
maps, direct shading, screen traces and the final reflection lookup stay
live as the camera moves.

The comparison uses 4,100 extra bytes in the compaction buffer for up to
64 native lights. It requires no GPU readback. With `auto`, DRP schedules
the full probe range and lets the GPU decide whether to reuse it, overriding
`drp.gi_probe_updates`. The GI diagnostics report `updates`, `snapshot_bytes`
and `update_reason`. A reason of `check lights` means the CPU found no
changes. It does not report the outcome of the GPU comparison.

Use `always` if a shadow caster can change without moving a registered
proxy. Examples include an animated mask or a rotating mesh whose bounding
sphere stays fixed. Alternatively, signal each such change in the same frame
with `msg.post("@render:", "gi_probe_dirty")`. This also refreshes surface
lighting when there are no probes. Moving baked walls still requires a rebake.

L1 volumes, skinned proxies and proxy overflow force a full solve.
A moving light or ball can also trigger a solve every frame.

## Selective updates for moving lights and proxies

Set `drp.gi_updates = selective` to try this with the existing 128-link bake.
It includes the stationary reuse and invalidation rules of `auto`. On load
DRP allocates another storage buffer at set 2, binding 13. It costs
`4 * (2 + 9 * patches + 10 * groups + ceil(occupied_links / 2))` bytes for
four bounces. DRP measures occupied links during upload, discarding verified
zero padding. Two patch IDs fit in one word, even across group boundaries.
Each history sample uses two words for three channels with 12 fraction bits
and the original float exponent. A zero threshold stores full floats and
adds `16 * (patches + groups)` bytes. Diagnostics report `selection_bytes`,
`selection_error` and `threshold`.
If the buffer cannot be allocated, DRP falls back to `auto`.
Custom renderers also need the `invert`, `changed`, `scatter` and
`selective` compute resources from the stock GI renderer.

The first solve builds a reverse index from each source group to every
patch it lights. On subsequent local changes the GPU compares the outgoing
linear RGB of each group with its last accepted value for that bounce.
When any channel changes by more than `drp.gi_threshold` (default
`0.0001`, range 0 to 0.01), all rows using that group gather again.
Other groups retain their accepted value so gradual changes accumulate.
The cutoff limits source radiance changes. Pixel error depends on the scene. Set it to
zero to propagate every nonzero change with full-precision history.

When more than roughly one eighth of groups change, the shader skips
marking and gathers all rows from the accepted values. A sun change,
a changed light count, an invalidation or the first stationary frame
after local motion refreshes the solution without the cutoff. Filters
and reflections still run on moving frames. Local changes in large
scenes benefit most. Try `auto` first on small or tightly connected graphs.

## Reusing only a relit probe atlas

The following settings apply with `drp.gi_updates = always`.
`drp.gi_probe_updates` controls how often DRP rebuilds the
depth-aware reflection atlas. The default `always` refreshes every probe
each frame. With `dirty`, a camera pan alone reuses the atlas. Diffuse
transfer, shadows, screen traces and view-dependent shading stay live.
No new bake or history texture is required.

DRP tracks fixed group gains, reflected sky, registered proxy spheres
and their emission. **Games using reuse must also signal changes to
native lights and other shadow casters.** The render script cannot see
all inputs to the GPU light buffer. For example, after changing a
light's transform, color or intensity, send this in the same frame.

```lua
msg.post("@render:", "gi_probe_dirty")
```

For continuous motion such as a sun drag, send
`msg.post("@render:", "gi_probe_dirty", { continuous = true })`
on every changed frame. With `dirty` both messages refresh all probes.
The experimental `staggered` setting alternates halves during continuous
motion, including proxy motion. The other half can lag one frame and
catches up on the first stationary frame. Use a regular notification
for a jump or switch. Keep `always` if changes cannot be tracked.

Both reuse modes start with a complete refresh and rebuild after leaving
the atlas path. Non-atlas paths, L1 volumes and overflow proxies retain
full updates. Check `probe_updates` and `probes_refreshed` in the GI
diagnostics. The latter counts probes scheduled in the current frame.
