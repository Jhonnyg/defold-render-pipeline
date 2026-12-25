# Helios · Bloom and auto exposure

The fixed camera looks into a gallery of emissive rings, strips and fine
markers. The scene uses stock glTF materials with
`KHR_materials_emissive_strength`, seven point lights and one ambient light.
The lights illuminate the floor and sculpture independently of bloom.

Build from the project root using the same platform and native extension
options as your other DRP builds.

## HDR bloom

```sh
java -jar "$BOB" --settings examples/post_effects/bloom.settings resolve build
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
java -jar "$BOB" --settings examples/post_effects/exposure.settings resolve build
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

For a moving-camera test, build with `--settings examples/sponza/exposure.settings`
and look between the bright courtyard and the shaded arches. Use the debug
panel to compare exposure modes in Sponza. The keyboard shortcuts above
belong to Helios.
