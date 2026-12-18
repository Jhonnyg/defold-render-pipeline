Cornell and Gallery now pin [Lightbaker 0.2.1](https://github.com/Jhonnyg/defold-lightbaker/releases/tag/v0.2.1). The renderer, shaders and native baker are unchanged. Existing DRP 0.1.0 bakes still work.

The Lightbaker release ZIP includes all five host tools. If you work from source and a tool is missing, the editor now offers to install the required version before baking. It verifies the download and keeps local builds intact.

## Try a sample

- [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/DRP-Cornell.zip) lets you dim the lamp with **J/K** and isolate bounced light with **I**.
- [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/DRP-Gallery.zip) lets you rotate the sun with the arrow keys and shoot balls with **Space**.

Extract the sample and open its `game.project`. Choose **Project → Fetch Libraries** and reopen the project. Right-click the `.surfacegi` file, select **Bake and Enable Surface GI in DRP**, then build and run. The first build needs an engine with the native extensions.

## Add it to your project

Add the [DRP ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/defold-render-pipeline-0.1.1.zip) and [Lightbaker 0.2.1 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.2.1/defold-lightbaker-0.2.1.zip) links to **Project → Dependencies**. Fetch the libraries and reopen the project. The Lightbaker release includes the native baking tools. Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.1.1/drp/features/gi/README.md).

## Upgrading from 0.1.0

Replace both dependency URLs with the links above, choose **Project → Fetch Libraries** and reopen the project. You can keep your existing bake. If you use an older release candidate, see the [0.1.0 migration notes](https://github.com/Jhonnyg/defold-render-pipeline/releases/tag/v0.1.0).

## Requirements

Surface GI requires compute shaders, storage buffers, float render targets and the DRP native extension. For desktop OpenGL, set `opengl_version_hint = 43` under `[graphics]` in `game.project`. Both examples already set this option.
