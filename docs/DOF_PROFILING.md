# Depth of field in Helios

26 December 2026 · [Lens settings](../drp/features/dof/README.md) · [Helios controls](../examples/post_effects/README.md#depth-of-field)

## Cinematic stabilization

The Cinematic measurements use the same Helios lens as High at
1920 × 1080 with a 24 px cap. Set focus to 0.78 m, f/1.1, motion on,
rack focus off and AA off. Play the camera path at a fixed 1/60 s step.
These runs used camera reprojection in a hidden Metal player on an M1 Pro.

| Measurement | High | Cinematic |
| --- | ---: | ---: |
| Mean absolute change in lamp brightness between adjacent frames | 2.01% | 0.49% |
| Median DoF fragment time during the pan | 3.48 ms | 3.90 ms |
| DoF targets, excluding shared resources | 33.0 MiB | 56.7 MiB |
| Fullscreen draws | 12 | 15 |

For the brightness check, track the four lamps immediately to the right
of the sphere and three cyan lamps above them. At each tenth frame from
10 to 100, compare that frame with its predecessor. Use a 53 × 51 pixel
window per lamp, moving the window with the row between pairs and keeping
it fixed within a pair. Sum the positive part of display luma minus 32
in 8-bit RGB (weights 0.2126, 0.7152, 0.0722). Average the absolute relative
change across the 70 pairs. The mean lamp signal fell about 0.2%.
The first version of Cinematic measured 0.28% variation but retained
too much old color during object motion. The revised filter trades some
smoothing for faster response.

For the timings, run High, Cinematic, Cinematic, High in that order. Pool
60 measured scene frames per run after 20 warm-up frames, using the
fragment timestamps described below. No readbacks during timing. GPU load
varied, so use the paired runs for comparison. The additional three draws
write the surface guide and stabilize the two fields. Each field retains
High's full spatial sampling budget.

For an interactive check, press **9**, then **3**, **4** and **5**. Each
jump should start with a single history sample. Press **6** and watch the
history count stay warm through gradual pulls. Check for trails along the
front frame. Repeat with TAA and use **8** for the spatial reference.

### Moving objects and reflections

Run the [Helios example](../examples/post_effects/README.md#depth-of-field)
at the lens settings above with the camera fixed, HUD hidden and AA off.
Compare High and Cinematic at the same 1/60 s steps, counting from frame 1.
Set `dof_demo.subject` to `rig` for the moving frame and lamps or `light`
for a moving blue reflection on stationary geometry. Motion starts after
frame 12, stops at 42, then reverses after 54 and stops at 63.

On the M1 Pro with the previous-transform engine changes, the motion
buffer showed about +21 px/frame on the near frame, −71 on the return
and zero during the holds. For each pixel, measure the largest absolute
RGB channel difference from High in 8-bit display output. This measures
departure from the spatial reference, including smoothing.

| Check | Initial Cinematic | Revised Cinematic |
| --- | ---: | ---: |
| Newly uncovered pixels, 99th percentile | 4 | 2 |
| Newly uncovered pixels, maximum | 21 | 6 |
| First stationary frame after crossing (43), full-frame maximum | 36 | 10 |
| First stationary frame after fast return (64), full-frame maximum | 31 | 7 |
| Light reversal (55), 95th percentile on changing pixels | 25 | 0 |

For the reveal check, use frames 20, 30, 42, 55, 62 and 63. Keep pixels
where the preceding depth was at most 0.62 m and the new surface was
at least 0.125 m farther away. The test player encoded view depth as
8-bit values over 0–2 m (previous code ≤ 79 and increase ≥ 16). This gave
349,858 samples. Camera-only Cinematic on stock Defold reached 1 at the
99th percentile and 18 at worst. For the light reversal, keep the 12,034
pixels where High changed by at least 32 levels in any channel from
frame 54 to 55. The 99th percentile fell from 29 to 1.

Repeat with TAA enabled on both tiers to include jitter and shared
velocity. At frame 43 the revised rig test peaked at 13 levels with TAA.
A small patch near the base can vary between runs even with High alone.
Two High captures at frame 20 of the light test differed by up to 41
levels there. Check a static pair before attributing an isolated difference
to history. These measurements cover rigid motion and reflections in Helios.

### Skinned animation and glass

A temporary Helios test on the same M1 Pro used the glTF sample Fox
(24 joints, Run clip) and a translucent pane with 25%, 50% and 75%
opacity bands. The model root stayed fixed at 0.51 m. The pane moved
at 0.36 m. The figure and pane were local test assets. The distributed
example uses the rig and light described above.

With the previous-transform engine, replay the same 64-frame sequence
first on High, then on Cinematic in the same process. Hold the camera
still, focus at 0.78 m and advance at 1/60 s. From frames 12 to 36,
move the clip cursor from 0.125 to 0.775 and slide the pane 0.214 m
across the shot. Hold through frame 44, return by 54 and hold again.
For the stationary pane, keep it near the center throughout.

| Case | Moving p99 | Moving maximum | First hold p99 | First hold maximum |
| --- | ---: | ---: | ---: | ---: |
| Animated model | 5 | 12 | 4 | 10 |
| Moving pane | 1 | 7 | 1 | 5 |
| Animation behind a fixed pane | 5 | 12 | 4 | 10 |
| Both moving | 3 | 12 | 2 | 10 |

AA was off. Compare the largest channel difference from High per pixel
on the 0–255 scale. Pool frames 13, 14, 20, 25, 36, 45, 46, 50 and 54
where High changed by at least 32 in any channel from the preceding
frame. For the holds, use those same changing pixels from 36 and 54
one frame later. With focus on the model at 0.51 m, the moving p99
for both subjects was 1. With stock Defold and camera reprojection,
the animated model reached 5 at p99 and 17 at worst.

In the velocity capture, reproject the model silhouette onto the previous
frame. Across 1.60 million moving-frame samples, 0.50% landed outside
the preceding silhouette, down from 13.51% without reprojection. This
check used velocity rounded to two-pixel increments. Both holds had
zero velocity. Adding the pane left the captured motion and depth of the
model unchanged. Glass inherits the focus and motion of the opaque scene.

**Slow glass and TAA.** Repeat with a pane travel of 8.86 mm (roughly
2 px/frame outward, 5 px/frame back). Compare frame 55 to 63, eight
frames apart at the same jitter phase, on pixels changing by at least 32
from 53 to 54. With AA off the largest change with Cinematic was 2.
With TAA, a narrow strip at the pane edge continued to settle. The 99th
percentile change was 77 with DoF off and 72 on both High and Cinematic.
Comparing High to Cinematic alone would miss this shared TAA artifact.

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
