# Anti-aliasing bridge

An unlit glTF model provides thin suspension cables, diagonal trusses,
curves, distant silhouettes and a flat sky. The camera starts still with SMAA
High enabled. A separate biplane can fly across the scene. The controls are drawn after AA.

## Run

From this directory, link the current branch of DRP once with `ln -s ../../drp drp`
(or copy the `drp` directory here). Open this example’s `game.project` in
Defold, or build with Bob from this directory.

```sh
java -jar "$BOB" --settings aa.settings resolve build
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
| **8** | Show raw TAA motion vectors |
| **9** | Show dilated motion vectors at the current TAA quality |
| **M** | Start or pause the biplane |
| **V** | Toggle model motion vectors during TAA |
| **Space** | Start or pause a slow pan |
| **R** | Reset the camera and history and hide the plane |
| **H** | Toggle the controls |

Switch between **1** and **2** while watching the long cable to the left of the
near tower. Press **Space** and watch the railings, then pause and use **4**
and **5** to inspect the SMAA passes. Press **6** or **7** and let a full cycle
accumulate. Compare the cables and the thin reflections on the water while
panning. **R** resets the camera and its history. To start in TAA, pass
`--config=drp.aa_method=taa` to the engine. A **SMAA FALLBACK** label means
the renderer could not run the temporal path.

For the [motion test](../../drp/features/aa/README.md#motion-vectors), use
the Defold `feature-motion-vectors` runtime and rebuild the extension with its SDK.
Press **6**, then **M**. Watch the wing struts crossing the suspension cables
and press **V** to compare **+ MV** (model and camera motion) with **CAM**
(camera only). Press **8** with vectors active. Only the plane should light
up until you pan the camera. Compare with **9** while the plane moves. The
motion field should extend one pixel past the silhouette. High covers the
four axial neighbors. Ultra also covers the corners. Pause both movements
and either view should turn black. Press **6** or **7** to return to the
resolved image and watch the background revealed behind the wings.

The bridge isolates geometry edges. To see the same AA modes on textured
surfaces with 4× anisotropic filtering, try the [filtering presets](../../drp/features/textures/README.md#try-the-profiles).
See [AA settings and integration](../../drp/features/aa/README.md) for your own renderer.
