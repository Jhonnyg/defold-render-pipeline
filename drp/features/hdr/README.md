# HDR and tone mapping

This feature ports the HDR portion of `defold-clustered-rendering-2` into DRP's
feature lifecycle. Opaque, alpha-masked, and transparent PBR surfaces render to
a full-resolution RGBA16F color target with hardware depth. Transparency blends
in linear space. A fullscreen pass applies exposure (`2^EV`), the POC's
ACES-style fitted curve, and the piecewise sRGB transfer function once.

This is HDR scene rendering with SDR presentation, not HDR10 display output.

[Depth of field](../dof/README.md) blurs linear color after exposure metering
and before bloom. Enabling `post.dof` requests a nearest-filtered depth
texture. If sampling is unsupported or allocation fails, HDR falls back to
ordinary depth. Transparent surfaces blend without writing depth, so their
blur follows the surface behind them.

[Bloom](../bloom/README.md) can supply an optional glow texture. The composite
adds it to linear scene color before the same exposure and tone mapping.
[Auto exposure](../exposure/README.md) can supply an automatic EV correction.
When active, the manual exposure setting becomes EV compensation.
[Grading](../grading/README.md) adjusts the exposed linear image before
tone mapping and applies an optional display LUT after sRGB conversion.
[Film](../film/README.md) applies vignette, grain and dithering in that order
to display sRGB after any LUT and before the backbuffer quantizes the result.

## Setup

Select `/drp/drp.render` as the project's renderer. DRP supplies its own
fullscreen triangle through the native extension, so scenes need no HDR game
object or collection. Existing projects can remove their `drp_hdr` instances.
Rebuild the native extension when upgrading; older engine binaries do not have
the fullscreen submission function and will fall back to LDR.

Custom render scripts must include the `drp_hdr_tonemap` material resource and
call the pipeline's frame/render hooks as the bundled script does. The HDR
feature submits its fullscreen entry during `begin_frame`, before scene drawing.

`medium`, `high`, and `ultra` enable HDR. `low` defaults to LDR but
can opt into HDR on devices that support it. Settings also work through custom
profiles or the existing runtime override API:

```lua
local drp = require("drp.drp")
assert(drp.set_runtime_overrides({
    rendering = {
        hdr = true,
        hdr_exposure = 1.0, -- +1 stop doubles scene intensity before tone mapping
    },
}))
```

Changes activate at the next frame boundary. Exposure defaults to 0 EV and is
clamped to [-16, 16]; invalid/non-finite values use 0. Exposure-only changes do
not reallocate targets. Setting `hdr = false` restores the original material
output conversion and releases the HDR target. Runtime overrides merge into
existing overrides, so changing exposure preserves unrelated settings. Use
`drp.clear_runtime_overrides("rendering.hdr_exposure")` to inherit the profile's
exposure again, or pass `nil` (or no argument) to clear all overrides.

## Integration and fallback

- The HDR module owns target allocation, presentation, and cleanup. Its
  `configure_scene` hook supplies the target and linear-output requirement to
  the pipeline's scene pass. The shared scene renderer selects the target and
  passes `drp_output_settings` to materials. HDR's `render_after_scene` hook
  presents the completed pass. Clustered lighting has no HDR dependency; see
  [scene rendering and feature stages](../../internal/README.md).
- The native extension owns the fullscreen geometry and retains the tone-map
  material. Render entries are submitted each active HDR frame and drawn by
  the `drp_hdr_tonemap` predicate by default. Grading uses
  `drp_grading_composite` with optional automatic exposure and bloom.
  Automatic exposure without grading uses `drp_exposure_composite` with
  optional bloom. Bloom alone uses `drp_bloom_composite`. All four shaders
  share the film constants, so film effects need no extra draw or texture.
  The renderer includes the material resource in the build without a scene
  component to keep it loaded.
  The shared geometry and cached materials survive pipeline reinitialization
  and release on engine shutdown before the render context is destroyed.
- All six DRP PBR surface shaders support both linear HDR and direct LDR output.
  Editor previews retain the existing display conversion. While HDR is active,
  the conventional opaque `model` predicate uses DRP's forward PBR override so
  built-in glTF materials do not apply an early display conversion. Custom shaders
  using that predicate must follow this PBR contract; custom effects need their
  own HDR-aware draw integration.
- Clear-color RGB values are linear scene values when HDR is active.
- The occupancy heatmap bypasses HDR and exposure so diagnostic colors remain
  unchanged. Frames without an active camera do not present stale scene color.
- Viewport changes recreate the target. Finalization, disabling HDR, and
  capability loss release it. Render scale is not implemented here;
  the target and cluster grid both use the window's physical pixel dimensions.
- Explicit `features.float_render_targets = false`, missing RGBA16F texture
  support, exceeded target-size limits, or failed allocation retain direct LDR
  rendering without disabling clustered lighting. In strict capability mode,
  unknown float-render-target support also disables HDR. In non-strict mode,
  allocation is attempted when support is unknown. Allocation failures retry
  on a profile reload/change or viewport change rather than every frame.
- A missing native bridge, or an older bridge without fullscreen support,
  retains direct LDR without allocating a target. If a fullscreen submission
  fails, that frame uses LDR; the next frame retries using the existing target.
- The compatibility export includes only portable HDR shaders and defaults to
  HDR off; enabling HDR there does not introduce compute or SSBO dependencies.

Defold render scripts do not support a `final()` callback. Runtime pipeline
teardown must call `drp.finalize()` from a valid render-script callback; normal
application exit uses engine/native-extension teardown.

`drp.get_feature_diagnostics("hdr")` reports requested/enabled state, actual
availability, fallback reason, dimensions, exposure, and
color allocation bytes (8 bytes/pixel, excluding backend-specific depth memory).

## Validation

`tests/hdr_spec.lua` checks target lifetime, resize/toggles, exposure, strict and
non-strict fallback, failed-allocation recovery, activation without scene
objects, per-frame fullscreen submission, missing/old native bridges, transient
submission recovery, stale-frame avoidance, and correct texture unbinding.
`tests/hdr_math_spec.cpp` compiles the
production GLSL math and checks exposure, highlight preservation, finite output,
monotonicity, and the sRGB boundary. The clustered integration test verifies
that HDR scene draws receive linear-output constants before the final resolve.

GPU smoke checks: run the cube or Sponza example, compare HDR off/on and EV
-2/0/+2, toggle the heatmap, switch quality, resize, and move the camera. Check
cutout coverage and transparent objects over bright backgrounds. The initial
port was exercised on the Metal SSBO engine; other backends still need live QA.
