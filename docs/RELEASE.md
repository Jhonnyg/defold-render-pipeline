Surface GI adds one bounce of diffuse light to static collections. Rotate the sun, dim baked lamps and move objects through the light without rebaking.

## Try a sample

- [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.2/DRP-Cornell.zip) lets you dim the lamp with **J/K** and isolate bounced light with **I**.
- [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.2/DRP-Gallery.zip) lets you rotate the sun with the arrow keys and shoot balls with **Space**.

Extract the sample and open its `game.project`. Choose **Project → Fetch Libraries** and reopen the project. Right-click the `.surfacegi` file, select **Bake and Enable Surface GI in DRP**, then build and run. The first build needs an engine with the native extensions.

## Add it to your project

Add the [DRP ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.2/defold-render-pipeline-0.1.0-rc.2.zip) and [Lightbaker 0.2.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.2.0/defold-lightbaker-0.2.0.zip) links to **Project → Dependencies**. Fetch the libraries and reopen the project. The Lightbaker release includes the native baking tools. Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.1.0-rc.2/drp/features/gi/README.md).

## Upgrading from RC1

The default `/drp/drp.render` keeps the experimental L1 volume shaders. Choose `/drp/surface_gi.render` for surface lighting without L1 or `/drp/clustered.render` for clustered lighting without GI.

If you copied a custom render file, remove the `drp_gi_spot_opaque`, `drp_gi_spot_mask`, `drp_gi_spot_skinned` and `drp_gi_reset` registrations. Keep the three `drp_gi_depth_*` materials. Sun and spotlight shadows now share these programs. Both shadow passes still run.

## Scope

Surface GI requires compute shaders, storage buffers and float render targets. It supports one static collection and eight shared sphere proxies for moving objects. Rebake after editing static geometry or moving a baked fixture. Use **Restore Previous Project Settings** before switching to a compatibility renderer.

Tested on Apple silicon with Metal using Defold 1.14.3 development tools and a local native engine. Other graphics backends still need validation.
