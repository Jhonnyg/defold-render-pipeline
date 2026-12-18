# Gallery

Fly around a sunlit room, dim the lamps and launch balls through the arch.
The room uses one bake. Rotating the sun updates its shadows and bounce
while the balls receive, reflect and block light.

This directory is a separate Defold project. Open **its** `game.project`.
The DRP repository's main project still opens Sponza.

## Open the release ZIP

The [Gallery release](https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v0.1.0-rc.3/DRP-Gallery.zip)
uses DRP 0.1.0-rc.3, Lightbaker 0.2.0 and Vantage 0.4.0. Extract the ZIP,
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
| V | Switch between the entrance, windows and skylight |
| Space | Enter ball mode and shoot along the crosshair |
| B, left click, R | Toggle ball mode, shoot at the pointer in ball mode, clear balls |
| Left and right arrows | Rotate the sun |
| J/K, N/M | Dim or brighten the skylight and art lights |
| G | Toggle bounce and indirect blocking by the moving models |
| I | Cycle through indirect, direct, receiver, binding and scene views |
| T | Toggle adaptive receivers |
| F1, F4 | Show the debug panel, return to normal rendering |

Try shooting at the foot of the arch. Press **I** once to isolate bounce,
then **G** to see how the balls affect the floor. **F1 → Surface GI** shows
the eight shared proxy slots. The room holds 24 balls. Those waiting for a
slot still move and cast live shadows.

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
