# Motion blur

Try the [Bridge motion preset](../../../examples/antialiasing/README.md#motion-blur).
Press **B** during a pan to compare the cables with and without blur. Press
**Space** to hold the camera still while the biplane crosses the bridge.
Use [Crossing planes and glass](../../../examples/antialiasing/README.md#crossing-planes-and-glass)
to check overlapping motion and blended materials.

## Enable it

Motion blur defaults to off. Add these settings to the existing `[drp]`
section of `game.project` and use an HDR profile.

```ini
[drp]
motion_blur_enabled = 1
motion_blur_shutter_angle = 180
motion_blur_max_radius = 16
motion_blur_motion_vectors = 1
motion_blur_transparent = 1
```

| Pipeline property | Default | Effect |
| --- | --- | --- |
| `motion_blur.enabled` | `false` | Enable the effect with TAA, SMAA or AA off. |
| `motion_blur.shutter_angle` | 180° | 0–360°. At 180°, a point moving 20 pixels between frames spans a 10-pixel trail, centered on its current position. |
| `motion_blur.max_radius` | 16 | Half the maximum trail length in pixels at 1080p. Set 0–32. The limit scales with viewport height up to 32 actual pixels. |
| `motion_blur.motion_vectors` | `true` | Request model velocities when supported. Disable to use camera motion alone. TAA has its own switch. |
| `motion_blur.transparent` | `true` | With model motion enabled, include blended surfaces at 50% opacity and above. |

A zero shutter angle or radius disables all three passes. The exposure
duration is a fraction of the interval between frames, so the same motion
at a higher frame rate produces a shorter trail. Changing shutter angle
does not change image brightness.

A custom render script can include `motion_blur = true` in the
[pipeline table](../../../docs/RENDER_GRAPH.md). To change a setting from
that script after initialization, call
`drp.set_feature_property("motion_blur.shutter_angle", 90)` before the next
frame. The **Motion blur** tab provides the same controls.

## Camera and model motion

The camera path reconstructs motion from scene depth and the previous
view-projection matrix, with TAA jitter removed. It runs without a custom
engine. The model path needs the [motion-vector engine and SDK](../aa/README.md#motion-vectors)
for previous rigid transforms and skinned poses. TAA and motion blur can
share one model pass. Opaque and masked vectors must match visible scene depth.
Missing model history support falls back to camera motion.

The first frame stays sharp. A camera switch, large camera jump, projection
change, resize, quality tier change, gap in rendering or pause over 250 ms
starts a new sequence. For a scripted cut, call `drp.reset_motion_blur()`
before `begin_frame` in the render script or send
`msg.post("@render:", "drp_reset_motion_blur")` from a game script.
Reset TAA history separately if active.

## Transparent surfaces

With model motion and `motion_blur.transparent` enabled, the shared model
pass draws the `drp_cluster_transparent` predicate once more using its private
depth buffer. The nearest visible fragment with at least 50% opacity supplies
the velocity. Lighter fragments keep the underlying motion. This leaves scene
depth intact for DoF and other effects.

The filter blurs opacity changes at the edge of a moving pane and reduces
smearing of background detail through a uniform tint. It still has just one
velocity and one composited color per pixel. A stationary pane can suppress
the motion of an object behind it. For thin glass or several overlapping
layers, try disabling **Transparent motion** to favor the background.

## Passes and cost

Automatic exposure meters the sharp image after any temporal resolve.
Motion blur reads that image and produces a separate linear HDR result
for DoF, bloom and presentation. TAA never accumulates the blurred image.

1. Find the longest shutter displacement in each 8 × 8 tile.
2. Keep up to two distinct shutter directions from nearby tiles that can
   reach the current tile. Store both in one RGBA16F texture.
3. Gather along the center motion, then composite incoming foreground
   trails back to front. Check depth, direction and reach at each tap.
   A single path uses up to 25 color samples including the center. Multiple
   paths share a limit of 49. Stationary tiles skip the gather loop.

One full-resolution RGBA16F color target and two tile targets cost about
16.3 MiB at 1920 × 1080. This excludes the shared depth attachment and the
optional model pass (about 23.7 MiB if it is not already active). The
effect requires HDR, sampleable depth, a positive camera depth range and
four fragment samplers. If setup fails, sharp scene color continues downstream.

For a custom renderer, include `drp.features.motion_blur.motion_blur` and
the three `drp_motion_blur_*` materials from the bundled renderers. Include
the [shared model motion materials](../aa/README.md#motion-vectors)
and `drp_taa_motion_transparent` for blended motion, or disable the
corresponding switches.

## Inspection and limits

- **Shutter motion** (`motion_blur.tiles`) shows the fastest displacement
  per tile. Right is red, left cyan, up green and down magenta.
- **Motion blur result** (`motion_blur.result`) shows the result at zero EV
  before DoF and bloom.
- `drp.get_feature_diagnostics("motion_blur")` reports availability, fallback
  reasons, history validity, model motion, fullscreen draw count and target
  bytes. A cut has `history_valid = false` and zero blur draws.

This is a single-frame screen-space approximation. It cannot recover hidden
or offscreen color. Overlapping motion in different directions can lose detail
and very long trails can show individual taps. Morph targets and custom
vertex deformation lack previous deformation data.
