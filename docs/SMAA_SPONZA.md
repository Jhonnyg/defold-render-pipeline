# SMAA 1x in Sponza

23 December 2026 · [SMAA settings](../drp/features/aa/README.md) · [Bridge controls](../examples/antialiasing/README.md)

**Start with High when enabling SMAA.** On this scene, Ultra reduced the
1080p motion error by another 1.7% relative to High. Both modes smoothed the
arches and angled railings. The banner weave and glossy trim still shimmered.
The larger opportunity is texture filtering.

## GPU cost

| Resolution | Mode | Median (ms) | p95 (ms) | Median increase vs Off (ms) |
| --- | --- | ---: | ---: | ---: |
| 1920 × 1080 | Off | 27.86 | 29.56 | — |
| 1920 × 1080 | High | 28.51 | 30.22 | +0.66 |
| 1920 × 1080 | Ultra | 28.92 | 30.56 | +0.99 |
| 3840 × 2160 | Off | 97.80 | 101.84 | — |
| 3840 × 2160 | High | 99.11 | 103.73 | +1.60 |
| 3840 × 2160 | Ultra | 99.53 | 104.79 | +2.45 |

The totals measure the whole frame on the GPU. The last column pairs each
frame with Off at the same camera pose in the same round, subtracts the two
durations, then takes the median. Subtracting the two column medians gives
a different number. The increase includes the cost of redirecting HDR output
and all three SMAA passes.

The first two 4K rounds had unusually fast stretches for some AA modes. The
table includes all six rounds. Restricting the estimate to the last four
gives +1.67 ms for High and +2.73 ms for Ultra. Treat the 4K deltas as
approximate. The base scene already exceeds a 16.67 ms GPU budget at both
resolutions.

Both presets use three full-resolution RGBA8 targets. On the HDR path they
add about 23.7 MiB at 1080p or 94.9 MiB at 4K, plus the 50 KiB lookup.

## Test conditions

- DRP `688d64a`, Defold 1.14.4 `0902205`, Apple M1 Pro, Metal. Medium profile
  with Forward+, HDR, half-resolution GTAO, the Sponza lights and transparent
  cube. Original non-mipmapped materials. No HUD, MSAA or vertical sync.
- A temporary engine build fixed the Metal drawable and DRP viewport to the
  requested resolution. It recorded `GPUEndTime - GPUStartTime` from completed
  frame command buffers. Waiting for completion before submitting another frame
  prevented overlap. These timings describe GPU work in isolation. They do
  not predict application FPS. All captures ran separately.
- A fixed camera script replaced interactive navigation. Each 80-frame block
  discarded the first 16 frames and kept one loop of 64 poses. For pose
  `i = 0…63`, `t = 2πi/64`. Position was
  `(3.866715 − 1.6(1 − cos t), 2 + 0.14 sin t, −0.802087 + 0.62 sin t)`.
  Yaw was `1.56483 + 0.19 sin t`, pitch was `0.23(1 − cos t)`, in radians.
- One warm-up block per mode preceded all six permutations of the three
  modes. Each configuration contributed 384 timed frames. Diagnostics
  confirmed the requested AA mode, dimensions, profile and feature availability.

## Inspecting motion

A separate 12-frame pan started at the example camera position, with yaw
increasing from 1.56483 radians by 0.00022 per frame. Each 1080p frame was
compared with its matching 4K Off capture, averaged over 2 × 2 pixels in
linear light. That higher-resolution reference can still contain aliasing
and differences in screen-space effects.

The first error is RMS luma difference in 8-bit display levels. Motion error
uses the same measure on consecutive frame differences over 11 intervals.
Lower means closer to this reference. A blurrier result can also score well,
so the crops matter.

| 1080p configuration | Image error | Motion error |
| --- | ---: | ---: |
| Off | 7.57 | 8.95 |
| High | 6.71 | 8.01 |
| Ultra | 6.58 | 7.87 |
| High with trilinear mipmaps | 6.57 | 5.39 |
| High with mipmaps and 4× anisotropic filtering | 5.33 | 5.35 |

## Texture filtering experiment

The default texture profile builds a single level and the clustered PBR
samplers select linear minification. In two separate temporary projects we
enabled mip generation and switched the clustered PBR and corresponding
depth samplers to trilinear minification. The second project also set
`max_anisotropy` to 4. We left the project defaults unchanged.

From left to right the columns show **Off**, **High**, **Ultra**, **High with
trilinear mipmaps** and **High with mipmaps and 4× anisotropic filtering**.
The rows show the arch edge, gilded pole, red banner, tile floor, gold
embroidery and the planter. Each crop is 144 × 96 pixels from the same
camera pose at 1080p.

![Matching Sponza crops across five filtering configurations](smaa-sponza-crops.png)

Ultra reduced motion error by 1.7% relative to High, while the trilinear
and anisotropic tests reduced it by 32.7% and 33.2% respectively. The
trilinear test lost detail on the floor and embroidery. The anisotropic
test kept the tile seams distinct, cutting the floor crop's image error
from 7.33 to 3.87. The banner still lost some of its fine weave.

Repeated 1080p runs with the same six mode orders measured 28.02 ms median
GPU time for High with trilinear filtering and 28.45 ms with 4× anisotropic
filtering. The original High result was 28.51 ms. The runs were separate,
so the 0.06 ms difference is too small to call a performance gain. Each
filtering test used its own Off control. High added 0.49 ms with trilinear
filtering and 0.53 ms with anisotropic filtering.

The [opt-in texture filtering preset](../drp/features/textures/README.md)
now lets you compare these modes in one build. The timings above come from
the earlier 1080p experiment with separate builds.

## Combined preset check

The [surface preset](../drp/features/textures/README.md#foliage-and-normal-maps)
adds coverage-preserving cutouts and normalized normal maps. We built its
content with Defold Bob `0184cd397e` and ran it on the existing `0902205`
Metal runtime with the DRP extension. At 1920 × 1080, the renderer kept
4× filtering on 80 surface samplers while switching from High to Ultra,
Off and back to High. The stationary scene returned to the same pixels
outside the debug panel. The [texture checks](../tests/README.md#checking-built-mipmaps)
also verified all 65 mip chains against the standard preset.
