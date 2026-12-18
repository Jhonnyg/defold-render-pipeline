Surface GI adds one bounce of diffuse light to static collections. Rotate the sun, dim baked lamps and move objects through the light without rebaking.

## Try a sample

- [Cornell box](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0/DRP-Cornell.zip) lets you dim the lamp with **J/K** and isolate bounced light with **I**.
- [Gallery](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0/DRP-Gallery.zip) lets you rotate the sun with the arrow keys and shoot balls with **Space**.

Extract the sample and open its `game.project`. Choose **Project → Fetch Libraries** and reopen the project. Right-click the `.surfacegi` file, select **Bake and Enable Surface GI in DRP**, then build and run. The first build needs an engine with the native extensions.

## Add it to your project

Add the [DRP ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0/defold-render-pipeline-0.1.0.zip) and [Lightbaker 0.2.0 ZIP](https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.2.0/defold-lightbaker-0.2.0.zip) links to **Project → Dependencies**. Fetch the libraries and reopen the project. The Lightbaker release includes the native baking tools. Follow the [Surface GI setup guide](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.1.0/drp/features/gi/README.md).

## Upgrading from RC3

Update the DRP dependency and fetch libraries. The renderer and shaders are unchanged. Existing RC3 bakes still work.

The examples now exclude Lightbaker’s restore file from the asset browser. If you keep an older sample, copy its new `.defignore` file or add `/cornell/cornell_gi/previous.settings` or `/gallery/gallery_gi/previous.settings` to your existing one. Keep the restore file on disk so **Restore Previous Project Settings** can use it.

## Upgrading from RC2

- Update the DRP dependency, fetch libraries and rebuild. The receiver shaders now use separate uniform buffer slots to avoid layout warnings when GI or filtering is off and in diagnostic views. Existing bakes still work.
- Both examples now request OpenGL 4.3. In your own project, set `opengl_version_hint = 43` under `[graphics]` if you use desktop OpenGL. The default 3.3 context lacks the storage buffers the renderer needs.
- Cornell now switches views only when you press **I**. If you already downloaded Cornell, replace `cornell/sphere.script` from the new example to fix flicker when changing the lamp or toggling the view.

## Upgrading from RC1

The default `/drp/drp.render` keeps the experimental L1 volume shaders. Choose `/drp/surface_gi.render` for surface lighting without L1 or `/drp/clustered.render` for clustered lighting without GI.

If you copied a custom render file, remove the `drp_gi_spot_opaque`, `drp_gi_spot_mask`, `drp_gi_spot_skinned` and `drp_gi_reset` registrations. Keep the three `drp_gi_depth_*` materials. Sun and spotlight shadows now share these programs. Both shadow passes still run.

## Scope

Surface GI requires compute shaders, storage buffers and float render targets. It supports one static collection and eight shared sphere proxies for moving objects. Rebake after editing static geometry or moving a baked fixture. Use **Restore Previous Project Settings** before switching to a compatibility renderer.

Tested with Defold 1.14.3 development tools and local native engines on Apple silicon with Metal and on Windows with DirectX 12, Vulkan and OpenGL 4.3. Both examples passed Linux x86-64 content and shader builds. Linux and mobile runtimes still need validation.
