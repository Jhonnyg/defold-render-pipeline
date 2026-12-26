## Changes since RC1

RC2 fixes gradual darkening in still scenes on DirectX 12, reproduced on a
GeForce RTX 3060 Ti. Automatic GI updates stay enabled. If you already use
RC1, update the DRP dependency, fetch libraries and rebuild. Keep your
Lightbaker 0.3.0 bakes.

## What's in 0.2.0

Surface GI supports up to four diffuse bounces and optional reflections.
Lightbaker captures the room once. DRP updates its reflections as lights change
and can add screen-space detail from moving objects.

## Try the release candidate

Download [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0-rc.2/DRP-Gallery.zip) for reflections and moving lights
or the [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0-rc.2/DRP-Cornell.zip) for diffuse lighting.

1. Extract the example and open its `game.project` in Defold.
2. Choose **Project → Fetch Libraries**, then reopen the project.
3. In Assets, right-click the `.surfacegi` file and choose **Bake and Enable Surface GI in DRP**.
4. When the bake finishes, build and run. In Gallery, press **V** once for a low view, **Space** to shoot and **H** to compare reflection modes. **Z** isolates reflections.

Gallery starts on **High** with **Auto** reflections. In **F1 → Surface GI**,
try **Standard** for probes alone or **Ultra** for better coverage behind
moving objects. The Cornell box uses diffuse GI without reflection probes.

## Install or upgrade

For your own project, add the [DRP 0.2.0-rc.2 ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.2.0-rc.2/defold-render-pipeline-0.2.0-rc.2.zip)
and [Lightbaker 0.3.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip)
links to **Project → Dependencies**. Fetch the libraries and reopen the project.
Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.0-rc.2/drp/features/gi/README.md).
If upgrading from DRP 0.1.x, restore the source project settings before
updating. Then rebake with Lightbaker 0.3.0. Enable **Bake Reflections**
in your `.surfacegi` file if you want reflections.

Surface GI requires compute shaders, storage buffers, float targets and a build
with the DRP native extension. Both examples request OpenGL 4.3 for desktop
OpenGL. The first build needs access to a Defold native extension build server.

Screen-space reflections can lose detail when objects leave the view.
The probes supply the static room in those areas. WebGPU support is experimental.
