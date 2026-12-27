# Depth of field in Helios

26 December 2026 · [Lens settings](../drp/features/dof/README.md) · [Helios controls](../examples/post_effects/README.md#depth-of-field)

## Low and High

Choose **Low** for a soft blur at a lower cost. Keep **High** for disc-shaped
highlights and finer detail at depth boundaries. Both tiers share the same
thin lens, focus distance and full-resolution depth composite. Press **7**
for Low or **8** for High in the example.

At 1920 × 1080 with a 24 px cap, Low used **20.9 MiB** and 10 draws with
both fields active. High used **33.0 MiB** and 12 draws. These figures
cover the pooled DoF targets, excluding HDR scene color and depth.

### GPU timings by tier

Median DoF fragment time on an Apple M1 Pro using Metal. The values in
parentheses are the range of the three individual run medians. The same
settings apply to both tiers. The default is f/1.1 at 1920 × 1080.

| Shot | High, ms | Low, ms | Reduction |
| --- | ---: | ---: | ---: |
| Near frame, 0.47 m | 2.93 (2.23–3.56) | 0.82 (0.53–1.22) | 72% |
| Sphere, 0.78 m | 3.84 (3.67–3.93) | 0.96 (0.81–1.10) | 75% |
| Rear lights, 1.18 m | 4.47 (4.31–4.72) | 1.12 (0.54–1.44) | 75% |
| Sphere, f/16 | 2.50 (2.23–3.08) | 0.69 (0.52–0.95) | 72% |
| Sphere, f/0.7 with a 48 px cap | 4.69 (3.77–5.50) | 0.80 (0.60–1.27) | 83% |
| Sphere, background only | 2.14 (1.78–2.72) | 0.61 (0.39–1.13) | 72% |
| Sphere, 1280 × 720 | 2.06 (1.48–2.33) | 0.47 (0.27–1.17) | 77% |

The sphere shot met the 1 ms goal in the pooled median. The rear lights
exceeded it, and individual runs varied substantially with GPU load.
Measure the target scene and device before setting a frame budget.

The hidden test player used the Helios setup described below. Each pair of
runs used the same build with `drp.dof_quality` set to `high` and `low`.
The order reversed for the middle pair. Each run skipped 20 scene frames,
then summed Metal fragment timestamps over the active DoF passes for each
of 60 frames. Each table entry pools 180 frames. No images were read back
during timing. A separate High/Low/Low/High run without pass counters
at the sphere mark measured **38.24 ms** versus **33.32 ms** of median
whole-frame GPU time across 120 frames per tier. GPU load varied between
sessions, so compare tiers within this experiment.

### Image and switching checks

The Low filter smooths the radius across depth changes before applying
a separable Gaussian. This reduced visible bands through the small rear
lamps. The highlights are softer than High's discs. Low approximates
foreground coverage using the expanded near bounds of neighboring tiles.

To check High, switch between the previous optimized shaders and the shared
shaders on consecutive frames of the same build. Hold the scene constant
within each pair. The nine static pairs and ten moving focus-pull pairs
matched exactly in 8-bit RGB. Switching High → Low → High while changing
fields and radius caps also reproduced the original image when restored.

## High optimization against master

The two bokeh gathers accounted for about 89% of the original DoF fragment
time at the center focus mark. The optimized path keeps the same ring
positions, HDR prefilter and normalization. It checks the smallest blur
radius in neighboring tiles to identify regions where one weight per
ring is sufficient. At depth edges it skips color samples with zero weight.

### Results at 1920 × 1080

Median time per frame summed across DoF fragment stages on an Apple M1 Pro
using Metal. The baseline was `3bb12f3`. Both fields were active.

| Lens setting | Baseline | Optimized | Reduction |
| --- | ---: | ---: | ---: |
| Near frame, 0.47 m | 2.79 ms | 2.21 ms | 21% |
| Sphere, 0.78 m | 3.29 ms | 2.84 ms | 14% |
| Rear lights, 1.18 m | 3.96 ms | 3.26 ms | 18% |
| Sphere, f/16 | 2.41 ms | 2.21 ms | 8% |
| Sphere, f/0.7 with a 48 px cap | 4.47 ms | 3.77 ms | 16% |

At the sphere focus mark the near gather fell from 0.87 to 0.70 ms and
the far gather fell from 2.05 to 1.74 ms. In separate runs with pass counters
disabled, **median whole-frame GPU time went from 38.50 to 37.70 ms**.
The whole frame includes the rest of the renderer. These measurements
apply to this scene, device and build.

### Method

- Build the [post effects example](../examples/post_effects/README.md) with
  `dof.settings`. Use the default f/1.1 and 24 px cap except where indicated.
  Leave bloom on, hide the HUD, disable camera motion and use a fixed step.
  Verify the render target size in physical pixels.
- In a temporary hidden test player, alternate the baseline and optimized
  shader paths on consecutive frames of the same scene. Use Metal timestamp
  counters at the start and end of each render pass’s fragment stage.
  Skip 20 warm-up frames and measure 60 frames per path. Sum the 12 DoF
  fragment durations per frame before taking the median. Stage durations
  exclude CPU work and can overlap other GPU work.
- For whole-frame time, use the difference between the Metal command
  buffer’s GPU start and end times. Run the original and optimized builds
  in A/B/B/A order twice, with 20 warm-up and 70 measured frames per run.
  Pool 280 measured frames per build. No images were read back during timing.
- The profiling hooks were local to the test player. The extension adds
  no timing hooks, readbacks or engine dependencies.

### Image checks

Compare rendered 8-bit RGB output on a separate run, keeping camera and
focus fixed within each pair. The static pairs covered all five settings
above, 6, 10 and 20 px caps, each field in isolation and the 720p preset
size. One channel in one pixel differed by one code value at f/16.
The remaining static pairs and all ten sampled pairs during a moving focus
pull matched exactly. Switching both fields off and restoring the original
lens reproduced the initial image.

### Work skipped

The default 1080p lens still uses 12 draws, 91 sample positions per active
gather and 33.0 MiB of pooled targets. With foreground blur off, it uses
8 draws and 29.0 MiB. At 720p the default cap scales to 16 px and both
fields together use 10 draws. A cap of 10 actual pixels or less needs
only the half-resolution level. The graph keeps the far fill available
when foreground blur is enabled, even if background blur is off.
