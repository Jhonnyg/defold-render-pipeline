# Gallery

Fly around a sunlit room, dim the lamps and launch glowing red balls
through the arch. The moving balls cast light onto the room, which then
reflects it onto nearby surfaces. After updating the arch mesh, rebake the
room and regenerate any local relit probes.

This directory is a separate Defold project. Open **its** `game.project`.
The DRP repository's main project still opens Sponza.

## Open the release ZIP

The published sample covers diffuse GI. For reflections use this branch and the development checkout below.

The [Gallery release](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.1/DRP-Gallery.zip)
uses DRP 0.1.1, Lightbaker 0.2.1 and Vantage 0.4.0. Extract the ZIP,
open `game.project`, choose **Project → Fetch Libraries** and reopen the project.
Right-click [gallery.surfacegi](gallery/gallery.surfacegi), choose **Bake and
Enable Surface GI in DRP**, then build. The engine needs the DRP native
extension. Use the same menu to check the bake, rebake or restore the original
project settings. On Windows, use DirectX 12, Vulkan or OpenGL 4.3.
The example requests OpenGL 4.3 when using OpenGL.
Skip the local scripts and go to [Try it](#try-it).

## Run from a development checkout

The local scripts target Apple silicon and Metal. Use JDK 25, Bob and the editor
from Defold 1.14.3 development builds, and a local engine with the DRP native
bridge. The tested engine is the 1.14.2 GPU clustering build (`8968a22`).
An unmodified engine lacks the bridge. These are the oldest builds verified
together with these scripts.

Set `BOB` to your Bob JAR or set `DYNAMO_HOME` to your SDK. Set `DMENGINE`
to the local engine executable, or place it at `bin/dmengine`.

**From a DRP checkout**, first run `./package.sh` here with `LIGHTBAKER`
pointing to the Lightbaker checkout. It needs the built plugin with Surface
GI preview, enable and restore, and the matching Apple silicon bake tool.
The script downloads the official Vantage 0.4.0 archive once. For an offline
build set `VANTAGE_ZIP` to that archive.

**With the three ZIPs already in `libraries/`**, skip packaging. Run these
commands in the Gallery directory.

```sh
./gallery.sh install
./gallery.sh inspect
./gallery.sh enable
./gallery.sh run
```

Install serves just the library folder on `127.0.0.1:18421` while Bob fetches
the ZIPs, then stops the server. Nothing is sent to a native build service.
The sample uses the local engine for DRP and only the authoring parts of
Lightbaker. Use the complete extensions when building your own engine.

Inspect should list the room model, a skipped moving sphere, the live sun,
one skylight and two art lights. Enable bakes 128 links per patch and
switches to a generated collection. Run checks the bake and builds before
launching. Use `./gallery.sh bundle` to produce `dist/DRP Gallery.app`.
The app is locally signed for testing.

## Try it

| Control | Effect |
| --- | --- |
| Right drag, WASD, Q/E | Look around, move, descend or rise |
| V | Cycle through the entrance, low camera, two floor views, ring, windows and skylight |
| Space | Enter ball mode and shoot along the crosshair |
| B, left click, R | Toggle ball mode, shoot at the pointer in ball mode, clear balls |
| Hold either Shift and move the mouse | Turn the sun horizontally and adjust elevation vertically |
| Left and right arrows, 0 | Turn the sun, reset its rotation |
| J/K, N/M | Dim or brighten the skylight and art lights |
| L | Toggle light reflected by the room from the red balls. Their direct light stays on. |
| Y | Cycle through ball light only, secondary bounce at 8× and the full scene. |
| G | Toggle the moving models’ reflection of other lights and indirect blocking. |
| H | Toggle rough reflections |
| U / O | Screen-space reflections alone or with normal-aware links |
| Z | Toggle the reflection view at 16× gain |
| 1 / 2 / 3 | Three levels, normal correction, eight directional lobes |
| 4 | Toggle baked rays on a DGI5 bake |
| 5 | Cycle through auto, 0.60 and 0.40 and exit the ramp |
| 6, 9 | Two local captures in the entrance room, with or without box projection |
| 8, P | One capture per room, with or without box projection |
| 7 | Toggle the roughness ramp |
| I | Cycle through diffuse bounce, reflections, direct light, receivers, bindings and scene |
| T | Toggle adaptive receivers |
| F1, F4 | Show the debug panel, return to normal rendering |

### See the secondary bounce

Press **Y** once to remove the sun, fixed lamps, ambient light and the
baked reflection captures. Follow the automatically moving ball through
the arch or use **Space** to shoot. Press **L** while looking at the ceiling
or the wall behind the arch. The ball and its direct pool of light remain
visible when the light reflected by the room is disabled.

With bounce enabled, press **Y** again to see just the light that traveled
from the balls to the room and then to another surface. This view uses
8× display gain. With **L** off or no balls, this view goes black. Press
**Y** a third time or **F4** to return to the full scene.

The Gallery replaces the oldest shot after eight balls so each can occupy
one GI slot. **R** clears the shots. **B** returns to the tour. Edit
[ball_light.lua](gallery/ball_light.lua) to change the emitted radiance.
The visible red material is in the sphere glTF. No rebake is required.

## Try the reflection experiment

Gallery starts in hybrid mode. Press **V** once from the entrance for a
low view of the polished floor, or four times for the gold-colored ring.
Press **Space** to shoot glowing red balls. Click the reflection button to
cycle through **2** (links), **6** (box-projected probes), **U** (screen
space) and **O** (hybrid). Use **Z** to inspect reflections alone.

Watch what happens to the floor as a ball leaves the frame. The screen
trace loses the ball. Hybrid fills the gap with a broad reflection from
the surface links. It cannot recover the ball's sharp offscreen image.

Hold **Shift**
and move the mouse to turn the sun. There is no need to click. The sun
stays between 2° and 88° above the horizon. Press **0** for its initial angle.

Use **I** twice from Scene to isolate indirect reflections at 16× gain.
Press **5** once for 0.60 roughness or twice for 0.40, then compare **1**,
**2** and **3**. The first uses three roughness levels on the smooth mesh.
The second follows the shading normal. The third
groups incoming light into eight directions. Flat surfaces keep the
three-level shader in all three modes. **F4** returns to Scene.

Compare **6** with **2** on the ring and floor. Try
**9** to remove box projection from the same two captures. **8** and **P**
repeat that comparison with one central capture. All four modes share a
single capture behind the arch. The F1 panel shows the active method.

The default RPB1 capture is frozen at the original sun angle. Turning the sun still
updates direct light and diffuse GI. Moving objects can sample probes but
do not appear in them. The sky and lamp controls do not relight a capture.
Press **0** for the most direct comparison. The included file works with
the supplied geometry. After changing the scene, run `./gallery.sh enable`
and then `./gallery.sh probes` with the experimental Lightbaker installed.
The sun direction and projection bounds are in `gallery/probes.txt`.

### Relight the boxes as the sun moves

After enabling GI in this checkout, run the commands below. The first uses
Blender in the background to link the boxes to the current surface bake.
Set `BLENDER` to the executable if it is outside Applications.

```sh
./gallery.sh relight
./gallery.sh run-relit
```

This starts in **X** with half-resolution SSR, relit probes, four diffuse
bounces and selective updates. The baker fits the eyes to glossy surfaces,
adds at most one probe for gaps and stores polished levels where needed.
The relit preset uses the
same sky as the surface bake. Set `gi_reflection_sky_gain` to zero in
`relight.settings` to isolate the reflected surfaces. Press **Z** and turn the sun
with Shift and the mouse. Compare with **O** for hybrid or **2** for links.
Use **6** for probes alone and **X** to return. The probe rays know only the static room. Balls can
light the patches but their moving silhouettes need a screen trace. Repeat
`relight` after rebaking the room. Plain `./gallery.sh run` still uses the
original capture when you switch to boxes.

To compare rough walls with the earlier probe-only shading, run
`./gallery.sh run-relit --config=drp.gi_probe_local=0`.
Press **6** for probes alone. Run without the override to restore the local lighting blend.
The polished floor and gold ring keep the sharper probe lookup.

Run `./gallery.sh relight` again to include static depth in an older probe
bake. Use **Probe depth mode** in the GI panel while viewing the floor
under the bench. Mode **0** uses the original boxes, **1** corrects the
lookup direction and **2** also checks visibility. The default **3**
corrects narrow reflections and uses the lamp distance stored with each
highlight. To start with depth
correction alone, use `./gallery.sh run-relit --config=drp.gi_probe_depth=1`.

### Compare the moving ball on the polished floor

Start the relit Gallery with half-resolution screen-space reflections.

```sh
./gallery.sh run-relit --config=drp.gi_reconstruction=9
```

Press **X** for half-resolution SSR with local probes, **6** for the same
probes alone or **O** for the older full-resolution SSR with transfer links.
Press **Z** to isolate reflections. The screen pass sees the red ball while
it is in view. Move it off screen and the floor returns to the static room
captured by the probes. **5** forces a common roughness, so leave that
override at zero for the polished floor.

Run `./gallery.sh relight` to include glossy receiver bounds in an updated
probe file. Registered balls keep SSR available even outside the floor
bounds. For a lookup comparison add `--config=drp.gi_probe_atlas=0` to
the launch command to use manual probe filtering.

Keep the same relit bake to compare distant reflections on rough surfaces.
Replace `adaptive` with `half`, `quarter` or `off` to change the sampling rate.
The polished floor uses the same screen trace in all four cases.

```sh
./gallery.sh run-relit --config=drp.gi_reconstruction=9 \
    --config=drp.gi_probe_depth=3 --config=drp.gi_rough_resolution=adaptive
```

To try automatic surface updates with four bounces, use the same relit bake.

```sh
./gallery.sh run-relit --config=drp.gi_reconstruction=9 \
    --config=drp.gi_bounces=4 --config=drp.gi_updates=auto --config=drp.gi_ssr_layers=1
```

Press **B** to hide the animated sphere and **R** to clear the balls.
Fly through the arch with the sun fixed. The surface lighting can now be
reused while the reflections follow the camera. Rotate the sun or shoot
a ball to trigger a full solve. Compare with `--config=drp.gi_updates=always`.

To compare moving balls with the same bake, replace `gi_updates=auto` with
`gi_updates=selective`. The GPU tracks changes at every bounce. The default
`--config=drp.gi_threshold=0.0001` ignores small differences until they
accumulate. Set the threshold to zero to test without this approximation.
The current Gallery bake uses about 7 MiB extra for the index and packed
history. Zero uses full-precision history. Rotating the sun still refreshes
every patch. Both `auto` and `always` use the streamlined diffuse shader
without allocating the index or per-bounce history.

To test atlas reuse alone, add `--config=drp.gi_probe_updates=dirty` to that
command. Press **B** for ball mode, clear any shots with **R** and pan with the sun fixed.
Then hold **Shift** and move the mouse or shoot a ball. The gallery signals each sun
change and DRP tracks registered balls. The tour sphere keeps changing
position, so it will also trigger updates. Compare `always` (default)
with `staggered` to check for a one-frame delay during motion.

### Optional experimental Lightbaker features

Package the matching Lightbaker checkout. The sample's `./gallery.sh enable`
opts in to smooth bindings on dense curved geometry. For the old vertex
bindings set `LIGHTBAKER_SMOOTH_CURVES=0` when enabling. To include optional
baked ray directions run `LIGHTBAKER_LINK_DIRECTIONS=1 ./gallery.sh enable`.
Key **4** needs that extra data. Standard editor bakes follow the environment
of the native tool and may omit both options.

See [how it works](../../drp/features/gi/README.md#experimental-rough-reflections).

## Edit and rebake in a development checkout

1. After installing, open `game.project` in Defold. To use **Fetch Libraries**
   again, keep `./gallery.sh serve` running in another terminal for that step.
   Stop it with Ctrl+C before running install again.
2. Open [gallery.collection](gallery/gallery.collection). Right-click
   `gallery` or `print_light` in the Outline and choose **Surface GI**. Use
   **Bake Only Selected Models** for the room or **Bake into Art lights**
   for the print light. The sample already contains these assignments.
3. In Assets, right-click [gallery.surfacegi](gallery/gallery.surfacegi).
   Choose **Preview Surface GI Setup**, then **Bake and Enable Surface GI
   in DRP**. Save edits and use `./gallery.sh run` with the local engine.
4. Change the intensity of `print_light` and save. **Check Surface GI Bake**
   should report a stale bake. Choose **Bake Surface GI** to refresh it.
   The equivalent commands are `./gallery.sh check` and `./gallery.sh bake`.
   Turning the sun or adjusting group gains at runtime needs no rebake.
5. Choose **Restore Previous Project Settings** or run `./gallery.sh restore`.
   This returns to the source room with live lights. The generated files
   remain available. Keep `gallery/gallery_gi/previous.settings` until you
   restore. Restore before committing edits to this example.

The [ball script](gallery/bounce.script) registers each new model.
The [lighting script](gallery/lighting.script) submits the current poses
once per frame and shares the F1 controls with the keyboard. Vantage handles
flight in [views.script](gallery/views.script). The room, artwork, physics
and controls are adapted from the Defold Lightbaker Gallery.
