# Helios · Post-processing examples

The fixed camera looks into a gallery of emissive rings, strips and fine
markers. The scene uses stock glTF materials with
`KHR_materials_emissive_strength`, seven point lights and one ambient light.
The lights illuminate the floor and sculpture independently of bloom.

From this directory, link the current branch of DRP once with `ln -s ../../drp drp`
(or copy the `drp` directory here). Open this example’s `game.project` in
Defold, or build with Bob from this directory.

## HDR bloom

```sh
java -jar "$BOB" --settings bloom.settings resolve build
```

Press **1** to disable bloom and **2** to enable it. Watch the orange ring
against the dark wall and the cyan strips along the gallery. The lights and
their specular highlights should remain visible in both modes.

**F1** opens the debug panel. In **Bloom**, raise the threshold to isolate
the brightest surfaces, then change the radius to compare the spread around
wide and narrow emitters. Keep HDR enabled. For a clean comparison, press
**F4** to return to the scene and **F1** to hide the panel.

## Automatic exposure

Use the exposure preset to compare adaptation with fixed manual exposure.

```sh
java -jar "$BOB" --settings exposure.settings resolve build
```

With the same gallery and fixed camera, a warm floodlight switches on and
off every four seconds. The emitters keep their original brightness. Watch
how the camera adjusts the whole image, including the ring and the strips,
after the light changes. The image should darken quickly in bright light
and brighten more slowly when the room goes dim.

| Key | Action |
| --- | --- |
| **3** / **4** | Choose manual / automatic exposure. |
| **Space** | Switch the floodlight and hold the new lighting. |
| **R** | Pause or resume automatic lighting changes. |
| **H** | Hide or show the lighting and key hints. |
| **F1** | Show or hide exposure settings. |
| **1** / **2** | Turn bloom off / on. It starts off for this comparison. |

Press **3**, then **Space** twice to see the light switch without adaptation.
Press **4** and repeat, waiting a few seconds between changes. Use the
**Exposure** tab to tune adaptation times and EV limits. **HDR → Exposure**
sets a fixed EV in manual mode and acts as compensation in automatic mode.

For screenshots, `--config=helios.hide_hud=1` hides the key hints and
`--config=helios.cycle_seconds=0` holds the initial dim lighting. A positive
value sets the duration of each lighting state in seconds.

## Color grading

Start with the Amber look, bloom enabled and automatic
exposure off.

```sh
java -jar "$BOB" --settings grading.settings resolve build
```

Press **3** to clear the lookup table (LUT), **4** for Amber, **5** for Cyan
or **6** for Identity. With neutral grading controls, **3** and **6** should
look nearly identical. Compare the sphere and the orange ring in Helios. Press **F1** to adjust grading and LUT
strength, or **H** to hide the hints. Helios retains **1** / **2** for bloom.

To start with a specific LUT, pass `--config=grading_demo.look=cyan` to the
engine. The choices are `none`, `amber`, `cyan` and `identity`. Add
`--config=grading_demo.hide_hud=1` for screenshots.

## Film effects

Choose the fixed Helios camera to inspect the edges of the frame.

```sh
java -jar "$BOB" --settings film.settings resolve build
```

Both scenes start with vignette, film grain, dithering and bloom enabled.
Automatic exposure and color grading start off.

| Key | Film effects |
| --- | --- |
| **3** | Disable all three effects. |
| **4** | Vignette only. Compare the corners with the center. |
| **5** | Grain only. Look at the smooth sphere or a shaded wall. |
| **6** | Dithering only. Check smooth gradients at native resolution. |
| **R** | Enable all three effects. |

**F1** opens the Film controls. The shortcuts preserve slider adjustments
and leave bloom unchanged. Helios retains **1** / **2** for bloom.
Press **H** to toggle the hints or start with `--config=film_demo.hide_hud=1`.

## Depth of field

The close-up uses Helios at 14% scale. A camera moves sideways and pans
back toward the core. The dark foreground frame and small colored lights
on the rear panels make it easy to see how highlights spread on either
side of the focus plane.

```sh
java -jar "$BOB" --settings dof.settings resolve build
```

| Key | Action |
| --- | --- |
| **1** / **2** | Turn depth of field off / on while keeping bloom unchanged. |
| **3** / **4** / **5** | Focus on the front frame (0.47 m), core (0.78 m) or rear lights (1.18 m). Each stops the automatic focus pull. |
| **6** | Start or pause a repeating focus pull between the three marks. |
| **7** / **8** | Switch to Low (separable blur) / High (disc bokeh, default). |
| **Space** | Pause or resume the camera movement independently. |
| **R** | Stop both movements and return to the initial composition and core focus. |
| **F1** / **H** | Toggle the lens controls / keyboard hints. |

Press **R**, then alternate **7** and **8**. Look at the shape of the
colored lights behind the sphere and the soft edges of the front frame.
Use `--config=drp.dof_quality=low` to start on Low.

Press **R**, then **5** to compare the shape of the lights with **4**.
In the **DoF** panel, raise the aperture f-number to bring more of the
shot into focus. Pause the automatic pull before adjusting focus by hand.

For a repeatable still, pass `--config=dof_demo.motion=0` and
`--config=dof_demo.hide_hud=1`. Set `--config=drp.dof_focus_distance=1.18`
to start with the lights in focus. For a moving test, enable
`--config=dof_demo.rack_focus=1`. The camera repeats every 12 seconds
and the focus pull repeats every 16 seconds.
