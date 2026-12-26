## DRP 0.2.2

This is a packaging-only release. The Gallery and Cornell downloads now
reference DRP 0.2.2 and continue to use Lightbaker 0.3.0. The renderer,
shaders, scene assets and bake format are unchanged from 0.2.1.
If you're already using 0.2.1, upgrading is optional.

[Material Studio](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.2/examples/materials/README.md)
is available in a Git checkout for testing roughness and reflections.

## Try the examples

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.2/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.2/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. In Assets, right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. When the bake finishes, build and run. In Gallery, press **V** once for a low view, **Space** to shoot and **H** to compare reflection modes. **Z** isolates reflections.

Gallery starts on **High** with **Auto** reflections. Change the profile
under **F1 → Surface GI**. Cornell uses diffuse GI without reflection probes.

## Install or upgrade

For your own project, add the [DRP 0.2.2 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.2/defold-render-pipeline-0.2.2.zip)
and [Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip)
links to **Project → Dependencies**. Fetch the libraries and reopen the project.
Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.2/drp/features/gi/README.md).

- **From 0.1.x**, restore the source project settings before updating.
  Then rebake with Lightbaker 0.3.0. Enable **Bake Reflections** in the
  `.surfacegi` file if you want reflections.
- **From 0.2.0, 0.2.1 or either 0.2.0 release candidate**, update the DRP dependency, fetch libraries
  and rebuild. Keep your existing Lightbaker 0.3.0 bakes.

Surface GI requires compute shaders, storage buffers, float targets and a build
with the DRP native extension. Both examples request OpenGL 4.3 for desktop
OpenGL. The first build needs access to a Defold native extension build server.

Screen-space reflections can lose detail when objects leave the view.
The probes supply the static room in those areas. WebGPU support is experimental.
