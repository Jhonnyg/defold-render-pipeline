## What's in 0.2.1

This patch streamlines the [examples](https://github.com/Jhonnyg/defold-render-pipeline/tree/v0.2.1/examples).
Gallery and Cornell remain available as standalone downloads.
[Material Studio](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.1/examples/materials/README.md)
is available in a Git checkout for testing roughness and reflections.

The root `game.project` now exports only the DRP library. Open each demo
from its own project. Removing Sponza, its duplicate assets and the older
clustered lighting and quality API demos saves about 130 MiB in a checkout.
Source archives now contain a single `game.project` so Defold can identify
the library reliably.

The renderer and bake format are unchanged from 0.2.0.

## Try the examples

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.1/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.1/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. In Assets, right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. When the bake finishes, build and run. In Gallery, press **V** once for a low view, **Space** to shoot and **H** to compare reflection modes. **Z** isolates reflections.

Gallery starts on **High** with **Auto** reflections. Change the profile
under **F1 → Surface GI**. Cornell uses diffuse GI without reflection probes.

## Install or upgrade

For your own project, add the [DRP 0.2.1 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.1/defold-render-pipeline-0.2.1.zip)
and [Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip)
links to **Project → Dependencies**. Fetch the libraries and reopen the project.
Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.1/drp/features/gi/README.md).

- **From 0.1.x**, restore the source project settings before updating.
  Then rebake with Lightbaker 0.3.0. Enable **Bake Reflections** in the
  `.surfacegi` file if you want reflections.
- **From 0.2.0 or either release candidate**, update the DRP dependency, fetch libraries
  and rebuild. Keep your existing Lightbaker 0.3.0 bakes.

Surface GI requires compute shaders, storage buffers, float targets and a build
with the DRP native extension. Both examples request OpenGL 4.3 for desktop
OpenGL. The first build needs access to a Defold native extension build server.

Screen-space reflections can lose detail when objects leave the view.
The probes supply the static room in those areas. WebGPU support is experimental.
