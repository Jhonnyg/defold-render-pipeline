# Gallery

Fly around a sunlit room, dim the lamps and launch glowing red balls
through the arch. The moving balls cast light onto the room, which then
reflects it onto nearby surfaces. The room and its reflections
share one Lightbaker setup. The project starts on **High** with **Auto**
reflections. Use **F1 → Surface GI** to change both while playing.

## Run the downloaded project

1. Open [game.project](game.project) in Defold. Choose **Project → Fetch Libraries**
   and reopen the project. The example uses DRP 0.2.0-rc.1, Lightbaker 0.3.0
   and Vantage 0.4.0.
2. Right-click [gallery.surfacegi](gallery/gallery.surfacegi) in Assets.
   Choose **Preview Surface GI Setup**. Check for the static room, a live
   sun, the Skylight and Art lights groups, and four reflection probes.
3. Choose **Bake and Enable Surface GI in DRP**. This creates the diffuse
   bake and the reflection file and switches to the generated collection.
   Choose **Check Surface GI Bake** to verify the pair.
4. Build and run. The first build compiles the native extensions.
   Use a desktop GPU with compute support.

Keep editing [gallery.collection](gallery/gallery.collection). After changing
a fixed light, save it and choose **Bake Surface GI**. To disconnect the bake,
choose **Restore Previous Project Settings** before removing generated files.

## Try it

| Control | Effect |
| --- | --- |
| Right drag, WASD, Q/E | Look around, move, descend or rise |
| V | Cycle through the entrance, low camera, two floor views, ring, windows and skylight |
| Space | Enter ball mode and shoot along the crosshair |
| B, left click, R | Toggle ball mode, shoot at the pointer in ball mode, clear balls |
| Hold Shift and move the mouse | Turn the sun horizontally and adjust elevation vertically |
| Left and right arrows, 0 | Turn the sun, reset its rotation |
| J/K, N/M | Dim or brighten the skylight and art lights |
| L | Toggle light reflected by the room from the red balls. Their direct light stays on. |
| Y | Cycle through ball light only, secondary bounce at 8× and the full scene. |
| G | Toggle the moving models’ reflection of other lights and indirect blocking. |
| H or Reflections | Cycle Auto → Off → Probes → Hybrid |
| Z | Toggle the isolated reflection view |
| I | Cycle through diffuse bounce, reflections, direct light, receivers, bindings and scene |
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

## Compare reflections

Press **V** once for a low view of the floor. Shoot a glowing ball with
**Space** and press **H** to compare the reflected room and ball.

- **Off** leaves diffuse lighting and direct highlights visible.
- **Probes** reflects the static room as the lighting changes.
- **Hybrid** adds visible details such as the moving ball. Objects outside
  the camera view can disappear from screen-space reflections.
- **Auto** follows [GI quality](https://github.com/Jhonnyg/defold-render-pipeline/blob/v0.2.0-rc.1/drp/features/gi/README.md#choosing-a-gi-profile).
  Try Standard for probes alone or Ultra for better coverage behind the ball.

The setup in [gallery.surfacegi](gallery/gallery.surfacegi) contains the
capture positions and boxes. **Bake and Enable Surface GI in DRP** builds
the surface and reflection files together. No Blender step is required.

The [ball script](gallery/bounce.script) registers each new model.
The [lighting script](gallery/lighting.script) submits the current poses
once per frame and shares the F1 controls with the keyboard. Vantage handles
flight in [views.script](gallery/views.script). The room, artwork, physics
and controls are adapted from the Defold Lightbaker Gallery.

## Run from a development checkout

The local scripts target Apple silicon and Metal. Use JDK 25, Bob and the editor
from Defold 1.14.3 development builds, and a local engine with the DRP native
bridge. The Metal smoke test uses the 1.14.2 GPU clustering build (`9165ad4`).

Set `BOB` to your Bob JAR or set `DYNAMO_HOME` to your SDK. Set `DMENGINE`
to the local engine executable, or place it at `bin/dmengine`.

**From a DRP checkout**, first run `./package.sh` here with `LIGHTBAKER`
pointing to a Lightbaker checkout with native reflection baking,
the rebuilt Bob plugin and the matching Apple silicon bake tool.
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
four relightable reflection probes, then switches to a generated collection. Run checks the bake and builds before
launching. Use `./gallery.sh bundle` to produce `dist/DRP Gallery.app`.
The app is locally signed for testing.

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
   remain available. Keep `gallery/gallery_gi/previous.tsv` until you
   restore. Restore before committing edits to this example.
