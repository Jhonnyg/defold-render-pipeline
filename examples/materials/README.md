# Material Studio

This chart tests glTF materials in the DRP surface GI renderer. The camera looks at white porcelain, silver and gold from top to bottom. Roughness increases from left to right through 0.05, 0.20, 0.40, 0.60 and 0.90. The two edge panels use a tangent-space normal map. The floor has roughness 0.11.

The room uses sky and luminous strips. There are no analytic lights. That makes missing indirect specular light easy to see. With reflections disabled, the pure metals should appear black. The other three modes use the glTF material’s RGB reflectance. Compare the silver and gold to check tint, the white row to check diffuse energy, and the window mullions on the leftmost spheres to check sharpness. Material Studio adds two sharper probe levels at roughness 0.05 and 0.20. Both use 32 × 32 faces. Roughness 0.40 and above uses the original 16 × 16 faces.

## Run on macOS with Apple silicon

Use a local DRP-enabled Defold engine, its matching Bob jar, Java, Python 3, rsync, Blender 5.3 and a built Lightbaker checkout with surface prebinding support. Set `BOB` and `DMENGINE` to absolute file paths. Set `LIGHTBAKER` to the Lightbaker checkout if it is not next to the DRP checkout. Set `BLENDER` to override the Blender executable.

From this directory, build once and run any of the four modes.

```sh
./studio.sh build
./studio.sh off
./studio.sh probe
./studio.sh hybrid
./studio.sh layer
```

Run `./studio.sh build` to update an older polished bake. Existing RPL6 files still work and use hardware filtering when the probe atlas is active. The new RPL7 bake also combines repeat hits on the same patch, preserving all 64 samples per texel.

For a comparison, use `POLISHED_SIDE=0 ./studio.sh build` for the original three levels or `POLISHED_SIDE=64 ./studio.sh build` to increase only the two polished levels. Run `./studio.sh build` again to restore the 32 × 32 test. These options apply to the build. They affect the size of the [probe file](../../tools/reflections/README.md#polished-surfaces) loaded even when reflections are toggled off.

The build generates the two glTF meshes, models and normal texture, then bakes into a separate project under `build/project`. All configurations share the same 128-link bake and three relightable probes. The main view uses four diffuse bounces, unit gain and material roughness, with HDR tone mapping and screen-space AO disabled. The first three commands after the build use High with reflections off, probes only and hybrid respectively. The `layer` command uses Ultra with hybrid reflections, adding the background capture and edge feathering.

| Input | Effect |
| --- | --- |
| 1 | Diffuse only |
| 2 | Projected relightable probes |
| 3 | Hybrid reflections using the layer setting chosen at launch |
| Space | Cycle through a stationary marker, moving marker and the empty rack |
| V | Switch between the full scene and the reflection pass |

The foreground marker uses the moving material. It stays out of the baked geometry and has no GI proxy. This keeps diffuse transport fixed while testing screen visibility. For the matching second camera, launch with `./studio.sh layer --config=studio.motion=hold`. Use `move` for animation. To start in the isolated reflection view, append `--config=studio.view=gi.specular`.

## Render the references

Run `./studio.sh cycles` for the two 1920 × 1080 reference renders. This produces `build/rack.exr` and `build/marker.exr` from the same world-space glTF, with the original metallic factors, colours, roughness and normal map. Cycles uses 256 and 192 samples per pixel respectively, one glossy bounce and up to eight diffuse bounces. Denoising is off.

Compare scene-linear RGB with the Combined pass. For the specular view, use `(Glossy Direct + Glossy Indirect) × Glossy Color`. Apply sRGB once for display. Material indices 1–15 follow row order, 16 is the floor, 17 is the fluted panels and 18 is the marker. Exclude silhouettes when comparing individual materials.

The command-line settings `studio.frames` and `studio.motion=move` together enable a repeatable 90-frame motion cycle, starting at frame 47. Without a frame count, motion follows real time and the application runs until closed.
