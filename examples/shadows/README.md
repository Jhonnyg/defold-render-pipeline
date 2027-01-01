# Shadow comparison

The initial camera frames three spheres at increasing heights above the floor,
thin fins, a staircase and a row of slats. A directional light, a blue spotlight and an
amber point light cast shadows together. The example uses built-in models
and `drp.set_clustered_lights()` with shared Lua state. It runs without
the optional native light component adapter.

From this directory, link the current branch once with `ln -s ../../drp drp`
or copy the repository’s `drp` directory here. Open `game.project` in
Defold or build with `java -jar "$BOB" resolve build`.

| Key | Action |
| --- | --- |
| **0** | Turn off shadows and keep the lights on |
| **1** / **2** / **3** / **4** | Hard / PCF / PCSS / PCSS High |
| **5** / **6** / **7** / **8** | Sun / spot / point / all three lights |
| **9** | Add a second sun to the trio and fit both sets of cascades in the same atlas |
| **T** | Cycle the contact light budget between 1, 3 and off |
| **L** | Stress test with ten overlapping point lights and a sun |
| **M** | Sweep a spot and a point light past a static point and sun |
| **Space** | Move or pause the middle sphere |
| **C** | Cycle through still, pan, dolly and orbit |
| **K** | Switch between cached maps and a full redraw every frame |
| **R** | Reset the camera and middle sphere, stop motion and invalidate cached maps |
| **F1** | Show or hide the debug panel |
| **H** | Show or hide the key hints |

Press **5** to isolate the sun and compare **1**, **2** and **3**.
With PCSS, look for a sharper contact shadow under the left sphere and a
wider penumbra under the raised sphere on the right. Press **8** and
**Space** to watch the middle sphere cast a moving shadow from each light.

Press **7** and switch between **2** and **3** to compare fixed PCF
with a point emitter of radius 0.24. Watch the edge of the left sphere's
shadow. Use **T** to compare the shadows at the bases of the thin foreground
slats. The example starts with contacts on the highest-priority light.
The pipeline defaults to no contact pass.

Press **L** to fill the High profile's 64 view updates. The two
highest-priority points use PCSS and the others keep PCF. In the debug
panel, vary **PCSS point lights** to compare the cost.

Press **M** with the camera and sphere still. After the first frame, the
debug panel should report 7 updated views and 10 cached views on High.
Press **K** to switch to all 17 updates. Watch for old shadows left behind
on the floor, especially as the point light reverses direction.

Press **C** to start a pan and **K** to compare cache modes. The example
enables caching by default and invalidates the maps on every frame that
moves the sphere. The pipeline default is off. Open the **Shadows** debug
panel to inspect cached and updated view counts. See [profiling results](../../docs/SHADOW_PROFILING.md).

For reproducible captures, pass `--config=shadow_demo.hide_hud=1`,
`--config=shadow_demo.light=sun` and `--config=drp.shadows_quality=pcss`
to the engine. The scene starts still. Choose `all`, `four`, `sun`,
`spot`, `point`, `sweep` or `stress` for the lights and `hard`, `pcf`, `pcss` or `pcss_high` for filtering.
Use `--config=shadow_demo.camera=orbit` to start a path (`still`, `pan`,
`dolly` or `orbit`), `--config=shadow_demo.cache=0` for full redraws and
`--config=shadow_demo.motion=1` to move the sphere immediately.
Use `--config=drp.shadows_contact_lights=0` for an atlas-only comparison
and `--config=shadow_demo.ao=1` to enable GTAO alongside contacts.
