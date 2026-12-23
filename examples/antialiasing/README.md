# Anti-aliasing bridge

A single unlit glTF model provides thin suspension cables, diagonal trusses,
curves, distant silhouettes and a flat sky. The camera starts still with SMAA
High enabled. The controls are drawn after AA.

## Run

Open the repository's `game.project` in Defold and fetch the project libraries.
Set **Bootstrap → Main Collection** to `/examples/antialiasing/aa.collection`
and build with the stock DRP renderer. Rebuild the native extension if the HUD
says **AA UNAVAILABLE** after upgrading.

For a separate build without changing the project's startup scene, run Bob
from the repository root with this example's settings file. Use the same
platform and engine options as your regular DRP build.

```sh
java -jar "$BOB" --settings examples/antialiasing/aa.settings resolve build
```

| Key | Action |
| --- | --- |
| **1** | Disable AA |
| **2** | SMAA 1x High |
| **3** | SMAA 1x Ultra |
| **4** | Show detected edges |
| **5** | Show blend weights |
| **6** | TAA High (8 jitter positions) |
| **7** | TAA Ultra (16 jitter positions) |
| **Space** | Start or pause a slow pan |
| **R** | Stop and reset the camera |
| **H** | Toggle the controls |

Switch between **1** and **2** while watching the long cable to the left of the
near tower. Press **Space** and watch the railings, then pause and use **4**
and **5** to inspect the SMAA passes. Press **6** or **7** and let a full cycle
accumulate. Compare the cables and the thin reflections on the water while
panning. **R** resets the camera and its history. To start in TAA, pass
`--config=drp.aa_method=taa` to the engine. A **SMAA FALLBACK** label means
the renderer could not run the temporal path.

The bridge isolates geometry edges. To see the same AA modes on textured
surfaces with 4× anisotropic filtering, try the [Sponza demo](../../drp/features/textures/README.md#try-it-in-sponza).
See [AA settings and integration](../../drp/features/aa/README.md) for your own renderer.
