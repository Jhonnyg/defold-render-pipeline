# Compatibility builds

DRP supports runtime quality changes on devices capable of loading its clustered
shaders. A device lacking compute or storage-buffer support needs a separate
compatibility build. Defold eagerly loads `.render` resources and model
materials before Lua runs, so selecting `drp.default_profile = low`
alone cannot prevent unsupported shader resources from being created.

If you enabled [Surface GI](../drp/features/gi/README.md), choose **Restore
Previous Project Settings** in Lightbaker first. The generated collection
omits the lights assigned to the bake. The exporter keeps your bootstrap
collection and custom resources, so exporting it directly can leave the
scene dark and include an unused bake. Turning off diffuse bounce alone
keeps the fixed lighting and its compute passes active.

Run the exporter from the project root.

```sh
python3 tools/prepare_compatibility.py --output /tmp/drp-compatibility
```

The output must be a new directory outside the source project. Build the output
with your usual Defold editor or Bob command. A host project containing its own
`drp` directory can be selected with `--project /path/to/project`.

The exporter:

- Preserves model and scene files, public material paths, material tags, and
  textures. It changes the three public DRP material resources to their
  conventional opaque, alpha-mask, and transparent shaders.
- Selects `/drp/compatibility.render`, containing only conventional material
  resources, and replaces the exported `drp.render`, `surface_gi.render` and
  `clustered.render` with the same contents.
- Sets `drp.clustered_resources = 0`. Requests for `medium`, `high`, or `ultra`
  resolve to low, even on a capable device. Applications cannot
  restore omitted shaders with `set_capabilities()`.
- Copies cached dependency archives when present, and excludes build outputs,
  Git metadata, and editor caches. The original project remains unchanged.

Only the standard DRP material/render resources are substituted. A host project
with additional custom compute or SSBO resources must exclude or replace those
resources itself. This export retains the project's other requirements,
including its Defold/native-extension revision and GLES shader settings.

Automatic selection between both shader families within a single portable
bundle requires engine support for deferred or optional shader resources. It is
not provided by this project-only export.

The compatibility renderer supports HDR, auto exposure, depth of field, bloom,
grading, film effects and GTAO without compute shaders or SSBOs. All default
to off in the low profile.
With a native fullscreen bridge and floating-point targets, enable HDR and
GTAO independently through runtime overrides. [Bloom](../drp/features/bloom/README.md),
[auto exposure](../drp/features/exposure/README.md), [color grading](../drp/features/grading/README.md)
and [film effects](../drp/features/film/README.md) require active HDR.
Auto exposure uses three fragment samplers. Grading uses four and accepts
horizontal 2D LUT strips. Vignette, grain and dithering run in the selected
HDR shader without additional samplers. Opaque/masked PBR materials declare
six texture slots including AO.

[Depth of field](../drp/features/dof/README.md) needs a perspective camera,
sampleable HDR depth and five fragment samplers. If the device cannot supply
a depth texture, HDR keeps its ordinary depth buffer and skips the blur.
