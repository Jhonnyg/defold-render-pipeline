# Forward+ shadow profiling

## What changed

The first version of `feature-shadows-v2` rebuilt all four sun cascades
whenever the camera moved far enough to change any snapped projection.
The scheduler now retains each valid cascade independently. Before reuse,
it checks all eight corners of the new slice in the cached light space,
including cascade overlap, room for filtering and the caster depth range.

With active shadow atlases, `cluster_depth_mode = auto` uses the full
cluster grid. This avoids a geometry pass with fragment atomics. The
receiver shader also skips shadow lookups for back-facing or unlit
contributions and specializes the directional and local sampling paths.

## Point PCSS and contact shadows

The updated [example](../examples/shadows/README.md) adds eleven thin
slats and a stress mode. These timings use the same scene geometry for
each comparison, the High profile, static cached casters and a pan of
0.006 world units per frame. The original implementation uses PCF for
every point. Directional and spot lights use PCSS throughout.

| Scene | Point filtering | Contact lights | Median GPU time |
| --- | --- | ---: | ---: |
| Sun, spot, point | Original PCF | 0 | 5.84 ms |
| Sun, spot, point | PCSS | 0 | 6.03 ms |
| Sun, spot, point | PCSS | 1 | 7.05 ms |
| Sun, spot, point | PCSS | 3 | 8.52 ms |
| Sun and ten points | Original PCF | 0 | 9.03 ms |
| Sun and ten points | 2 PCSS, 8 PCF | 0 | 12.54 ms |
| Sun and ten points | 10 PCSS | 0 | 19.51 ms |
| Sun and ten points | 2 PCSS, 8 PCF | 3 | 14.90 ms |

The hidden Defold 1.14.4 player ran Metal at 1920 × 1080 on Apple M1 Pro.
Each row pools command-buffer timings 21–80 from two runs, with the
second sweep in reverse order. VSync, AA, GTAO, HUD, readbacks and
per-pass counters were off. Contact timings therefore include the shared
depth prepass. Results depend on screen coverage and GPU load.

All eleven lights fit. The first frame rendered four sun cascades and
60 point faces. The point PCSS budget limits filtering cost even when
all maps are cached. Start with two soft points on High and raise
`shadows.max_pcss_point_lights` only after measuring. Use **L** in the
example to select the stress scene and **T** to cycle the contact budget.

In separate captures, the point-only PCF image matched the original.
All eight stationary frames with contacts matched one another. During
an orbit with the moving sphere and eleven shadow lights, invalidating
the cache matched full redraws on all eight sampled frames. In Cornell,
two contact lights changed 0.47% of the combined image. The indirect-only
comparison varied by at most one 8-bit channel value. Screen-space
contacts can still break up on thin slats or disappear at the frame edge.

## Sponza

The larger scene uses Sponza from `feature-shadows` at `45d0619` plus three
instances of Kay Lousberg’s CC0 Knight from Defold’s modelc tests. Sponza
has 262,267 triangles including 34,940 masked triangles across three
double-sided materials. The knights use 41 joints each and different
phases of `Running_A`. The test uses a sun with four cascades, a sweeping
spot, a moving point and a stationary point. Together they occupy 17 views.

### Moving lights and casters

A partial update previously interleaved viewport clears and caster draws.
On Metal the moving point retained old depths after the spot had drawn.
The renderer now clears every dirty tile before drawing the first caster
in that atlas. The static point keeps all six cached faces. For a small
reproduction, press **R**, then **M** in the [shadow example](../examples/shadows/README.md).
Compare with **K**. The fixed camera and stationary casters should give
7 updated and 10 cached views after warmup.

Each row compares eight 1080p frames against full redraws at the same
poses. A changed pixel has any nonzero 8-bit RGB difference.

| Test | Pixels changed | Maximum channel change |
| --- | ---: | ---: |
| Sponza, moving lights, before batched clears | 42.0782% | 250 |
| Sponza, moving lights, after batched clears | 0.0001% | 101 |
| Sponza, moving lights and camera | 0.0017% | 65 |
| Sponza, moving lights, camera and knights | 0.0001% | 55 |
| Small example, moving lights | 0% | 0 |
| Small example, moving lights, camera and GTAO | 0.0017% | 11 |

The Sponza comparisons still have isolated large pixel differences.
Repeating a full redraw in the hall also changed 0.0001% of pixels with
a maximum difference of 101. With the knights running, the script called `drp.invalidate_shadows()` on
every pose change, so all 17 views were redrawn. After stopping motion
at frame 14, the six captures from frames 19 through 40 were identical.

Two-frame controls changed only the caster pass. Skipping skinned casters
changed 11.31% of the hall image. In a plant close-up, skipping the masked
casters changed 9.38% of pixels and treating them as opaque changed 7.73%.
This checks that alpha and skinning affect shadows. The foliage was static.

Disabling atlases also exposed a missing lighting path for skinned models.
Conventional opaque and skinned receivers now use clustered shading with
supplementary lights even when maps are unavailable. Replacing all 22
opaque Sponza slots with Defold's glTF material changed 0.0002% of pixels
with shadows either on or off. With these replacements, explicit raster
ranges without shadows and compute ranges with shadows each matched their
respective full-grid references in two frames.

### GPU cost before receiver optimization

The camera moved through the hall with the point, spot and knights in
motion. The second point stayed fixed. The High profile used a 25-unit shadow distance, no AA and no
GTAO. The hidden Defold 1.14.4 player ran Metal at 1920 × 1080 on Apple M1 Pro
with VSync and the HUD off. Timings pool GPU command buffers 21–80 from two
runs per row in opposite order, without readback or pass counters. The
lights came from `drp.set_clustered_lights()`.

| Sun and spot | Moving point | Static point | Contact lights | Median frame GPU time |
| --- | --- | --- | ---: | ---: |
| Off | Off | Off | 0 | 5.64 ms |
| PCF | PCF | PCF | 1 | 11.92 ms |
| PCSS | PCF | PCF | 1 | 15.97 ms |
| PCSS | PCSS | PCF | 1 | 18.88 ms |
| PCSS | PCSS | PCSS | 1 | 21.08 ms |
| PCSS | PCSS | PCSS | 0 | 20.16 ms |

## PCSS optimization

The filter now reads opposite blocker probes in pairs and advances four
golden-angle directions per loop iteration. PCSS keeps 12 search samples
and 16 filter taps. PCSS High keeps 16 and 32. Both retain the four
contact comparisons, the original disk radii and cube-face blending.
A shortcut that treated every blocked probe as proof of full shadow
changed 0.49% of the image in two frames, so it was discarded.

The main scene also [primes hardware depth](../drp/features/shadows/README.md#pcss-depth-prepass)
for active soft shadows. With one contact light, this adds a depth-only
draw of scene geometry alongside the separate linear-depth pass. It
requires no additional texture. With priming disabled, optimized PCSS took
20.12 ms in the same scene. Most of the gain comes from skipping hidden
receivers.

### Paired GPU measurements

The Sponza pan above ran with one contact light and all 17 views redrawn
each frame. Each row pools two runs per version, with the second sweep
in reverse order. Medians use 120 whole-frame GPU command buffers per
version, excluding the first 20 records of each launch. The reference is
the shadow branch immediately before this optimization. All runs used the
same hidden Metal player, M1 Pro and 1080p settings as above.

| Filter | Before | After | Change in GPU time |
| --- | ---: | ---: | ---: |
| Hard | 10.33 ms | 10.54 ms | +2.0% |
| PCF | 11.89 ms | 12.11 ms | +1.8% |
| PCSS sun and spot, PCF points | 16.06 ms | 13.30 ms | −17.1% |
| PCSS | 21.00 ms | 16.78 ms | −20.1% |
| PCSS High | 26.63 ms | 19.47 ms | −26.9% |

In separate counter runs the opaque pass fell from 18.03 to 13.35 ms.
The two atlas passes together took 0.75 and 0.69 ms respectively. The
small [example](../examples/shadows/README.md) with a static sun, ten
overlapping points and 64 cached views went from 13.80 to 14.22 ms.
Disabling priming there measured 14.15 ms. Check the target device and
scene before assuming an improvement. Hard and PCF skip priming and
share the receiver shader with PCSS.

For a 16.67 ms GPU budget on Sponza, set
`shadows.max_pcss_point_lights` to zero and keep PCSS on the sun and spot.
Full PCSS narrowly missed the budget even before enabling AA or GTAO.

### Image checks

The comparison uses the largest absolute 8-bit RGB channel difference per
pixel. A second run of the optimized Sponza pan itself varied at 0.0001%
of pixels with a maximum change of 65. Sparse large differences remain.

| Comparison | Frames | Pixels changed | Maximum change |
| --- | ---: | ---: | ---: |
| Sponza pan, original vs optimized PCSS | 8 | 0.0002% | 129 |
| Sponza pan, original vs optimized PCSS High | 2 | 0.0004% | 55 |
| Plant close-up, original vs optimized | 2 | 0.0002% | 4 |
| Moving lights, cached vs full updates | 8 | 0% | 0 |
| Camera-only TAA, priming on vs off | 8 | 0.0015% | 8 |
| Cornell Surface GI, priming requested vs disabled | 2 | 0% | 0 |

All six stationary captures after stopping on frame 14 were identical.
The Cornell run confirmed that Surface GI skips priming. With a single
point light downgraded to PCF by the point budget, diagnostics also
reported `depth_primed = false`. Linux and Windows checks compiled the
example’s shader resources. Runtime measurements cover Metal only.

## Earlier cascade cache measurements

The original scene, before the slats and point PCSS, used the High profile,
PCSS, four cascades, one spot and a point light with six faces. The camera
translated by 0.006 world units per frame along X. Casters stayed still.
The baseline was the first shadow implementation on top of `28e8e7a`.

| Static geometry during pan | Previous median GPU time | New median GPU time | View redraws over 60 frames, before → after |
| --- | ---: | ---: | ---: |
| Cache off | 9.96 ms | 5.58 ms | 660 → 660 |
| Cache on | 9.95 ms | 6.03 ms | 240 → 4 |

Measurements used a hidden Defold 1.14.4 player on Apple M1 Pro with
Metal at 1920 × 1080, VSync off, no AA, no GTAO and the HUD hidden. Each
median pools 60 GPU command-buffer timings per run across two runs after
discarding the first 20 records of each run. Runs alternated in A/B/B/A
order. GPU readbacks and per-pass counters were disabled during timing.

In separate runs with per-pass counters and raster ranges forced on both
versions, the opaque pass fell from 5.06 to 4.10 ms. The grid change
accounts for much of the remaining gain in this scene. The cache reduces
draw work, but the cached run took slightly longer here. A dense light set
can make full-grid assignment more expensive. Measure on the target device
before overriding [cluster depth mode](../drp/features/clustered/README.md#tile-depth-ranges).

## Stability checks

Fixed-step captures compared caching with full redraws at the same camera
pose. The difference metric is the largest absolute RGB channel change
per pixel in the 8-bit output. The comparison measures deviations from
the live renderer. It cannot detect shimmer shared by both paths.

| Camera or caster motion | Compared frames | Pixels changed | Maximum channel change |
| --- | ---: | ---: | ---: |
| Pan, 0.006 units/frame | 16 | 0.0007% | 12 |
| Dolly, 0.055 units/frame | 16 | 0.0007% | 12 |
| Orbit, 0.0042 radians/frame | 16 | 0.0006% | 12 |
| Orbit with moving sphere and invalidation | 8 | 0% | 0 |

Stopping the pan after frame 14 produced identical captures on frames
19, 20, 39 and 40. To check interactively, press **C** in the example
to change camera paths, **K** to switch caching, **Space** to animate the
sphere and **R** to return to the start. The interactive paths ease in
and out. The timed runs used constant steps in a temporary test build.

## Surface GI

A fixed Cornell box capture with the new atlases disabled matched the
original GI image exactly. With an extra directional and point light,
enabling their shadow maps changed 5.83% of pixels in the combined image.
The indirect-only view matched exactly in the final run. One earlier
repeat varied by one channel level. The two world-space GI projections
remain independent of the camera.

The hardware checks used `drp.set_clustered_lights()`. Native component
registration needs a matching engine SDK. Graph tests cover the mixed
receiver bindings and fallback when only eight fragment textures fit.
