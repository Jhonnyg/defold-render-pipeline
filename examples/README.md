# DRP examples

Each example has its own project. The repository root contains the DRP library.

| Example | What to try | How to start |
| --- | --- | --- |
| [Shadows](shadows/README.md) | Press **5** for the sun, compare filters with **1–4**, then press **8** and **Space** for moving shadows under all three lights. | Link or copy `drp/` from `feature-shadows-v2` into `examples/shadows/` and open [game.project](shadows/game.project). DRP 0.3.0 predates this example. |
| [Gallery](gallery/README.md) | Rotate the sun, shoot glowing balls and compare reflections with **H**. | Extract the [Gallery ZIP](https://github.com/Jhonnyg/defold-render-pipeline/releases/latest/download/DRP-Gallery.zip) and open its `game.project` in Defold. For local builds on Apple silicon, use the [checkout scripts](gallery/README.md#run-from-a-development-checkout). |
| [Cornell box](cornell/README.md) | Press **I** to isolate the bounce and **J/K** to change the lamp intensity. | Open [cornell/game.project](cornell/game.project) in Defold. |
| [Material Studio](materials/README.md) | Compare porcelain, silver and gold across five roughness values and four reflection modes. | On Apple silicon, follow the [setup guide](materials/README.md#run-on-macos-with-apple-silicon) and run `./studio.sh build` in `materials/` to generate the scene. |

For Gallery and Cornell, choose **Project → Fetch Libraries**, reopen the
project and right-click its `.surfacegi` file. Choose **Bake and Enable
Surface GI in DRP**, then build and run. Press **F1** to open the debug panel.

See [Helios](post_effects/README.md) for the post-processing demo.
See [Bridge](antialiasing/README.md) for the anti-aliasing and [motion blur](antialiasing/README.md#motion-blur) demos.
