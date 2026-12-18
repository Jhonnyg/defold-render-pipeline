Try one-bounce diffuse global illumination on static surfaces with a moving sun, adjustable baked lights and moving objects.

## Start with a sample

- [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.1/DRP-Cornell.zip) lets you dim a lamp with **J/K** and isolate bounced light with **I**.
- [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.1/DRP-Gallery.zip) lets you rotate the sun with the arrow keys and shoot balls with **Space**.

Extract the sample and open its `game.project`. Choose **Project → Fetch Libraries** and reopen the project. Right-click the `.surfacegi` file, select **Bake and Enable Surface GI in DRP**, then build and run. The first build needs an engine with the native extension.

## Use it in your game

Add the [DRP ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.1/defold-render-pipeline-0.1.0-rc.1.zip) and [Lightbaker 0.1.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.1.0/defold-lightbaker-0.1.0.zip) links to **Project → Dependencies**. Use these release assets so you get the native bake tools and skip the large example assets. Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.1.0-rc.1/drp/features/gi/README.md).

## Scope

Tested on Apple silicon with Metal using Defold 1.14.3 development tools and a local native engine. Other graphics backends still need validation. Surface GI requires compute shaders, storage buffers and float render targets. It supports one static collection and eight shared sphere proxies for moving objects. Rebake after editing static geometry or moving a baked fixture. Use **Restore Previous Project Settings** before switching to a compatibility renderer.
