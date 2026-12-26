## What's in 0.2.0

Surface GI supports up to four diffuse bounces and optional reflections.
Lightbaker captures the room once. DRP updates its reflections as lights change
and can add screen-space detail from moving objects.

Choose **Standard** for two diffuse bounces and probe reflections.
**High** adds two more bounces and half-resolution screen-space reflections.
**Ultra** adds a second layer behind moving objects to improve reflection coverage.
DRP reuses lighting while a scene is still. This release fixes the gradual
darkening seen on some DirectX 12 devices in RC1.

## Try the examples

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. In Assets, right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. When the bake finishes, build and run. In Gallery, press **V** once for a low view, **Space** to shoot and **H** to compare reflection modes. **Z** isolates reflections.

Gallery starts on **High** with **Auto** reflections. Change the profile
under **F1 → Surface GI**. Cornell uses diffuse GI without reflection probes.

## Install or upgrade

For your own project, add the [DRP 0.2.0 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0/defold-render-pipeline-0.2.0.zip)
and [Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip)
links to **Project → Dependencies**. Fetch the libraries and reopen the project.
Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.0/drp/features/gi/README.md).

- **From 0.1.x**, restore the source project settings before updating.
  Then rebake with Lightbaker 0.3.0. Enable **Bake Reflections** in the
  `.surfacegi` file if you want reflections.
- **From 0.2.0 RC1 or RC2**, update the DRP dependency, fetch libraries
  and rebuild. Keep your existing Lightbaker 0.3.0 bakes.

Surface GI requires compute shaders, storage buffers, float targets and a build
with the DRP native extension. Both examples request OpenGL 4.3 for desktop
OpenGL. The first build needs access to a Defold native extension build server.

Screen-space reflections can lose detail when objects leave the view.
The probes supply the static room in those areas. WebGPU support is experimental.
