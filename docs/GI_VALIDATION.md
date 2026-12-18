# Surface GI qualification

16 December 2026 · [Gallery setup](../examples/gallery/README.md) · [GI API](../drp/features/gi/README.md)

The feature branch preserved the experimental renderer’s output in the six
test scenes. Keep full reconstruction as the default. Adaptive receivers
helped Amberwick but made Bistro slower. Both scenes exceeded a 16.67 ms
frame budget on this Mac with either mode.

## What was measured

- Feature `9617b91`, experimental reference `f5d2948`, GI-free control
  `eb50c9a` (master). Each pair used the same models, camera, lights and
  native DGI4 bake with 128 links per patch.
- Apple M1 Pro, 16 GiB, AC power, Metal. Defold 1.14.2 GPU clustering build
  `8968a22` with the DRP bridge. The four larger scenes had mesh cluster data.
- Medium profile at 1920 × 1080, fixed camera, hidden GUI, no requested frame
  cap. Two runs per configuration with the order reversed. We pooled frames
  49–156 from each run for 216 intervals total. These are elapsed times between
  game updates including presentation waits. They include the whole scene.
- Separate 1024 × 600 Metal readbacks. We checked Scene and indirect
  diffuse in both modes. Adaptive checks also covered direct lighting,
  receivers and disabled bounce. We added two Bistro views and the GI-free
  control.
  The large fixtures and earlier Cycles renders remain external to DRP.

## Frame intervals in milliseconds

Each pair is **median / p95**. The adaptive setting uses the one-cell limit.

| Scene | Experiment full | Feature full | Experiment adaptive | Feature adaptive |
| --- | ---: | ---: | ---: | ---: |
| Gallery | 8.23 / 10.14 | 8.37 / 9.97 | 8.50 / 9.57 | 8.25 / 10.40 |
| Sun Hall | 8.44 / 10.28 | 8.42 / 11.19 | 8.12 / 10.21 | 8.27 / 11.26 |
| Sponza | 8.61 / 9.81 | 8.33 / 10.06 | 8.50 / 9.71 | 8.29 / 10.22 |
| Amberwick | 22.07 / 23.08 | 22.17 / 23.22 | 20.86 / 21.46 | 21.27 / 21.66 |
| Saffron Quarter | 14.83 / 15.36 | 14.33 / 15.11 | 14.08 / 14.94 | 14.25 / 15.93 |
| Bistro | 24.10 / 25.05 | 22.85 / 23.27 | 24.05 / 24.42 | 24.18 / 24.77 |

With 24 balls in Gallery, the adaptive result was 8.20 / 9.94 ms against
8.27 / 9.42 ms. Eight proxies contributed, 16 waited, and all slots cleared.

Longer adaptive runs with 624 intervals per version put Amberwick and
Saffron within 0.21 ms of the reference median. Sun Hall averaged 8.33 ms
on both branches but its p95 rose from 9.25 to 10.56 ms. With a 60 Hz cap
the p95 gap shrank to 0.25 ms. At uncapped 2560 × 1440 it was 0.05 ms.
The cause of the pacing variation remains open.

## Memory in MiB

GI storage buffer sizes matched exactly between branches. They exclude the
shadow targets. Peak is the higher macOS process footprint of the two full
runs, including assets, engine and transient allocations.

| Scene | Compressed bake | GI buffers | Experiment peak | Feature peak |
| --- | ---: | ---: | ---: | ---: |
| Gallery | 11.0 | 30.8 | 253.0 | 254.7 |
| Sun Hall | 4.5 | 22.3 | 216.3 | 214.7 |
| Sponza | 12.4 | 33.9 | 598.4 | 597.0 |
| Amberwick | 40.8 | 90.8 | 1013.3 | 994.9 |
| Saffron Quarter | 27.5 | 84.2 | 723.9 | 675.9 |
| Bistro | 66.1 | 123.5 | 1292.1 | 1206.9 |

## Image differences

Across 49 pairs, the largest difference was 92 of 614,400 pixels in
Amberwick with bounce disabled. Some differences were high contrast.
Repeating the same build reproduced many of these pixels at geometry edges.
The largest change in either indirect energy or local error against Cycles
was under 0.003 percentage points between branches.

| Camera | Adaptive indirect / Cycles | Local error |
| --- | ---: | ---: |
| Gallery | 103.2% | 10.7% |
| Sun Hall | 101.1% | 9.3% |
| Sponza | 88.4% | 28.1% |
| Amberwick | 83.6% | 55.9% |
| Saffron Quarter | 82.0% | 34.8% |
| Bistro awning | 80.2% | 30.9% |
| Bistro aisle | 88.6% | 26.2% |
| Bistro terrace | 75.1% | 33.5% |

Energy compares total indirect luminance over the reference mask. Local
error sums absolute differences in 4 × 4 luminance blocks and divides by
total reference luminance. It includes reference sampling noise. The
paving and recessed surfaces still disagree visibly in Amberwick.
Under the Bistro awning, the red bounce is present but weak.

For the comparison, linearize the indirect readback and reduce it to
the 512 × 300 reference. Gallery uses sun only. Amberwick and Saffron
exclude the fixed group and scale the live sun by 4/9.2 to match Cycles.
Bistro uses 8× bounce strength for readback, divided out in linear space.
Use the earlier masks excluding material edges in Bistro and the common visible
receiver mask for the other scenes. Keep exposure identical within a pair.

## Compatibility and release scope

- The original Gallery without a GI path matched master pixel for pixel.
  Median / p95 was 11.09 / 11.40 ms versus 11.05 / 11.32 ms on master.
  Peak footprint rose from 140.7 to 143.6 MiB. No GI buffers were allocated.
- The default renderer still packages seven GI compute programs and the GI
  materials. The control’s bundled game data grew from 464,631 to 667,698
  bytes excluding the engine. The compatibility export contained zero
  compute programs. Restore the original collection before exporting.
- Disabling bounce in a baked collection keeps the visibility passes and
  fixed direct terms. Use the original collection to measure GI-free cost.
- Gallery and Amberwick also loaded and rendered on Metal with ordinary
  Defold 1.14.3 mesh submission (`e0019e1`) and the DRP native bridge.
  The mesh culling experiment is optional for these checks. A stock engine
  without the bridge cannot run this GI path.
- The [regression checks](../tests/README.md) passed, including a clean
  Gallery install, changed-light rejection, rebake, restore and both bundles.
  The release samples use the Lightbaker distribution with native host tools.
  Other platforms and GPU families remain unqualified.
