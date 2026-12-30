## DRP 0.3.0

This release adds anti-aliasing, texture filtering and HDR camera effects.
The [render graph](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/docs/RENDER_GRAPH.md)
schedules passes and lets TAA, motion blur and depth of field share scene
depth and model motion. You can enable each effect independently.

### What's new

- **Anti-aliasing** — Choose SMAA 1x or temporal AA with camera reprojection,
  velocity dilation and history rejection. Both offer High and Ultra presets.
- **Textures** — Use mipmap profiles and switch between bilinear, trilinear
  and up to 16× anisotropic filtering at runtime.
- **Motion blur** — Set the shutter angle and limit the blur radius.
  Camera blur works with AA on or off.
- **Depth of field** — Set focus distance and aperture. Choose Low for
  quarter-resolution blur, High for disc bokeh or Cinematic to stabilize
  bright highlights as the camera moves.
- **Exposure and bloom** — Control how quickly the camera adapts to changes
  in light and adjust the threshold, radius and tint of HDR bloom.
- **Color and film** — Adjust white balance, contrast, saturation and
  three-way color grading. Apply a PNG LUT, vignette, film grain or dithering.

### Install or upgrade

Add the [DRP 0.3.0 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/defold-render-pipeline-0.3.0.zip)
to **Project → Dependencies**, replacing any older DRP entry. Choose
**Project → Fetch Libraries**, reopen the project and rebuild the native
extension. Use a Defold build with the modular built-in glTF shaders.

For Surface GI, also add the [Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip).
Projects upgrading from DRP 0.2.x can keep their Lightbaker 0.3.0 bakes.
From DRP 0.1.x, restore the original project settings before upgrading
and [rebake the source collection](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/drp/features/gi/README.md).

### Try the camera effects

With a bundled renderer, add these settings to the existing `[drp]` section
of `game.project` to try TAA, automatic exposure and bloom.

```ini
[drp]
default_profile = medium
aa_method = taa
aa_quality = high
exposure_enabled = 1
bloom_enabled = 1
```

In a Git checkout of `v0.3.0`, use [Bridge](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/examples/antialiasing/README.md#motion-blur)
to compare motion blur with **B** during a pan. In the [Helios depth of field preset](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/examples/post_effects/README.md#depth-of-field),
press **7**, **8** or **9** to compare Low, High and Cinematic.

### Standalone examples

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.3.0/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. Right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. Build and run. Press **F1** to adjust the renderer while playing.

### Compatibility

- Camera motion works without model history. Motion vectors for rigid and
  skinned models require a [matching engine and SDK](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/drp/features/aa/README.md#motion-vectors).
  With TAA, slowly moving glass can leave a brief [residual edge](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/docs/DOF_PROFILING.md#skinned-animation-and-glass).
- The optional [foliage and normal map filters](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.3.0/drp/features/textures/README.md#foliage-and-normal-maps)
  require a Bob or editor build with those filters. The standard PBR
  texture profile works without them.
- Surface GI needs compute shaders, storage buffers and floating-point
  targets. The standalone examples request OpenGL 4.3 on desktop OpenGL.
  The first native build needs access to a Defold extension build server.

[Full changes since 0.2.2](https://github.com/Jhonnyg/defold-render-pipeline/compare/v0.2.2...v0.3.0)
