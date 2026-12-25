# Helios · HDR bloom

The fixed camera looks into a gallery of emissive rings, strips and fine
markers. The scene uses stock glTF materials with
`KHR_materials_emissive_strength`, seven point lights and one ambient light.
The lights illuminate the floor and sculpture independently of bloom.

Build from the project root using the same platform and native extension
options as your other DRP builds.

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
