# Relightable reflection probes

This experiment uses the static shape of a room and lets its light change.
For the playable example see [Gallery](../../examples/gallery/README.md#relight-the-boxes-as-the-sun-moves).
The existing DGI4 or DGI5 bake stays unchanged.

## Bake a test scene

Use Blender in background mode. The script uses Blender's bundled NumPy,
mesh BVH and KD-tree. Blender 5.3 was used for the tests. This is a research
tool for pretransformed, world-space glTF or GLB triangles in one buffer.
It treats triangles as opaque, including cutouts. Omit sky domes, glass,
actors and objects outside the static GI bake from the export.

    blender -b --factory-startup --disable-autoexec --python-exit-code 1 \
        --python tools/reflections/bake.py -- scene.glb scene.giz probes.txt scene.rpl

The [layout](../../examples/gallery/gallery/probes.txt) starts with an
optional sun line, ignored here, followed by a count and up to eight records.

    probes 1
    probe 3 0 1.65 0
    box -4 0 -5 4 4 5
    influence -5 5 -6 6 1 1

The first number is the layout mask (1 for room, 2 for local, 3 for both).
The next three are the eye position. Give the projection box as minimum XYZ
and maximum XYZ. Influence uses minimum and maximum X, minimum and maximum Z,
then the two edge fade distances. Use overlaps to blend neighboring captures.
Check Blender's counts for each eye. A recovered hit is part of the matched
total. The baker first checks the closest eight surface samples. If none
qualify, it checks up to 48 with stricter normal and plane limits and tests
the segment between the hit and sample against the mesh. Unsupported hits
stay black. Only rays that escape the mesh see the sky.

Add the .rpl alongside the .giz in the project's custom resources, set
drp.gi_probe_path to the .rpl resource, enable drp.gi_specular and use
drp.gi_reconstruction 5. For the same lighting groups a camera turn alone
does not require a new capture. Editing the geometry or layout or rebaking
the .giz requires regenerating the sidecar.

### Fit captures to glossy surfaces

Pass `--fit-eyes` to try moving each capture point toward the glossy
surfaces it can see. Keep the same box and influence records. Compare
the reported eye positions with the original layout, particularly near
partitions and doorways.

The baker traces a 32 × 32 cubemap from each original eye. It weights
visible triangles inside the box and influence by their solid angle,
smoothness and metallic factor. Only materials with a minimum roughness
below 0.5 attract the eye. The baker moves at most a quarter of the way
toward their weighted centre. It shortens a move that would cross
geometry and skips a destination too close to a surface. A matte room
keeps its original capture points.

The fitted positions live in the new `.rpl`. The source layout and
surface transfer bake stay unchanged. The atlas size and probe count
stay fixed, but the number of unique patch hits can change the file
and buffer sizes. Omit the option for exact control of capture points.
This only considers static materials. It cannot anticipate moving
reflectors or a runtime roughness override.

### Extend coverage beyond the local boxes

Try `--cover-gaps 1` first. The baker can add one local capture where
visible geometry falls outside the XZ influence of every local box.
It samples the first surface along rays from the existing eyes, after
`--fit-eyes` if enabled. Larger, smoother and more metallic surfaces
get priority. The eye stays on a clear ray toward the group of hits.
The generated influence uses the group's footprint and the original
fade distances. Room-only layouts keep their original coverage.

The argument limits **additional** captures. The layout still fits at
most eight in total. Each extra capture adds relighting work, storage
and texture memory. Inspect the printed positions and compare from the
playable area before raising the limit. The baker cannot see around
corners, and the boxes can include geometry behind blockers. Author
a separate eye for an adjoining room. Omitting the flag keeps the count
unchanged.

## Polished surfaces

Append `--polished-side 32` or `--polished-side 64` to the bake command to
add GGX levels at roughness 0.05 and 0.20. Both use the same 64 × 64 capture
and 64 samples per filtered texel. The three broader levels and the depth
cube stay at 16 × 16. The renderer blends adjacent levels up to 0.40.
Omit the option for the smaller three-level bake.

Start at 32 for scenes with shiny metal or polished floors. Check the
reflected shapes while moving the camera. Higher resolution preserves finer
detail but can make projection errors and missing objects more obvious.
The [Material Studio](../../examples/materials/README.md) chart shows both effects.

### Choose levels from the materials

Add `--material-aware` to choose polished levels per probe. It uses 32 × 32
faces by default. You can combine it with `--polished-side 64`. Each probe
uses the lowest roughness of any static primitive overlapping its XZ
influence, including the fade.

| Lowest roughness in the influence | Extra levels |
| --- | --- |
| Below 0.20 | 0.05 and 0.20 |
| 0.20 to below 0.40 | 0.20 |
| 0.40 or higher, or no receivers | None |

A metallic-roughness texture or an unknown material extension keeps both
levels. Only the baked glTF materials are considered. If a moving object,
a material swap or a runtime override needs a smoother surface, the probe
uses its sharpest available level. Screen hits can still show sharper
detail. Use `--polished-side 32` without `--material-aware` for games where
glossy objects can move anywhere. Rebake after changing materials.

## Match the sky

Set the reflected sky to the same **linear radiance** used by the surface
bake. These values from Gallery belong in the project's `[drp]` section.

```ini
gi_reflection_sky_red = 0.14
gi_reflection_sky_green = 0.19
gi_reflection_sky_blue = 0.27
gi_reflection_sky_gain = 1
```

The default sky is black. The base lighting group scales the authored color.
If a feature supplies a live sky through `pass.gi_daylight.sky` or the volume
override, it replaces the authored color and already includes time of day.
The gain applies to either source. Set it to zero to remove the reflected
sky. It leaves diffuse skylight and the visible background alone.

## Reflect glowing surfaces

The baker reads static glTF emissive factors, strength and sRGB textures.
It samples the glowing triangles directly, so small bulbs can contribute
even between capture rays. It checks which samples the probe can see and
weights each one by its apparent area. Three roughness levels use the same
GGX filter as reflected patch light.

Use the **Reflected emission** slider or set `drp.gi_probe_emission` to
scale all captured emitters together. The default is 1. Set it to 0 to
compare the same bake without them. The sky and lamp groups remain
independent. If a lamp switch also turns off every glowing mesh, include
`probe_emission = 0` in the same `gi_lighting` message.

This affects reflections only. The visibility, colors and texture patterns
come from the static mesh. Regenerate the .rpl after changing them. The
capture cannot follow moving emitters or resolve occlusion from every
receiver position. Textures use bilinear filtering and the same opaque
geometry assumption as other probe rays.

## Check rough surfaces

In modes 4 and 5 the shader uses the lighting at the receiver for broad
reflections. This keeps light from a distant part of the box from dominating
nearby rough paving. It still uses the box for sharp detail and sky visibility.
Run with `--config=drp.gi_probe_local=0` to turn off this approximation.
The switch works with existing RPL2 files. No extra probes or rebake are needed.

## Check depth correction

Regenerate the .rpl with the current script to include depth. With box
projection (modes 4, 5 and 9), change **Probe depth mode** in the GI panel
or pass one of these settings when starting the example.

| Setting | What to look for |
|---|---|
| `--config=drp.gi_probe_depth=0` | Original box projection, useful as a control |
| `--config=drp.gi_probe_depth=1` | Correct the reflected direction and the apparent size of glowing meshes |
| `--config=drp.gi_probe_depth=2` | Also favor probes with a clear view and attenuate blocked emitters |
| `--config=drp.gi_probe_depth=3` | Correct narrow reflections and use compact emitter distances for all roughness levels (default) |

Depth comes from the same first-hit rays used to build the reflection.
It includes geometry that has no matching patch. The baker keeps the mean
and mean square of inverse range over each 4×4 block. Wide variation often
means a silhouette or a sky opening. The shader reduces the correction
there. The visibility estimate uses the same depth data at the receiver
and along the reflected path. When every probe has poor support, the
shader falls back to the corrected reflection to avoid black patches.

For polished levels, the shader checks the spread of captured depths
and how far the estimated hit lies along and across the reflected ray.
At grazing angles it fades hits that fall below the receiver's tangent
plane. The transition accounts for the footprint of a depth texel and
the receiver's roughness. A mixed
footprint or a projected hit behind the receiver can falsely reflect a
bright surface. Where the local GI estimate is reliable, the shader
limits these highlights toward the incoming diffuse radiance. This is
an approximation and can attenuate real highlights near silhouettes.
Clear sky retains its contribution. The same check works on existing
RPL6 and RPL7 files with depth correction enabled.

Glowing meshes also have their own direction and range estimate. Their
apparent area changes with distance. Where several lights contribute from
different directions, the shader trusts that estimate less. Depth is
static and can miss thin blockers or geometry hidden behind the first hit.
The cube modes and bakes without polished levels retain their original behavior.

## What is stored

The baker traces a 64 by 64 first-hit map on each cube face and matches
hits to nearby surface samples on the same side. It uses 64 GGX-distributed
patch indices for each output texel at roughness 0.40, 0.60 and 0.84. Each
16 by 16 face includes a one-texel guard band. The compute pass averages
current diffuse radiance from these patches every frame. This captures
the response of static geometry to changing light, including illumination
from an emitter proxy. It cannot reflect the proxy itself or a moving occluder.

RPL2 stores a magic number, probe count, face size and DGZ1 bake tag as
little-endian words, then three 128-float dielectric BRDF tables. Each probe
stores the same 16 metadata words as RPB1 followed by 5,832 lists of 64
unsigned 16-bit indices. 65535 means no patch. After all probe records,
one byte per texel stores the number of escaped rays (0 to 64) in the same
order as the texels. This adds 5,832 bytes per probe. Total size is 1,552
bytes plus 752,392 bytes per probe. Older RPL1 files still load with zero
sky visibility. Regenerate the .rpl to include the new matches and sky.
RPL3 appends one RGB9E5 word per texel after all sky counts, adding
23,328 bytes per probe.

By default the baker writes RPL5. Its prefix starts with the four bytes `RPL5` and
a little-endian uint32 box count. Each box stores world-space minimum
XYZ followed by maximum XYZ as six signed little-endian 32-bit integers
in units of 1/64, rounded outwards. More than 256 candidates collapse
to one enclosing box. The runtime strips this prefix before upload.

The remaining bytes are an RPL4 file. After the sky counts it has a 32-bit flag
(1 for emission, 0 otherwise), then all guarded depth cubes. Each has
6 × 18 × 18 pairs of UNORM16 moments of 8 / (8 + distance), with zero
for sky. With emission enabled, the RPL3 color words follow, then one
guarded cube per probe of four UNORM16 values per direction. These store
the mean emitter direction remapped to [0, 1] and the encoded harmonic
distance, weighted by the broadest GGX lobe and luminance.

Compared with the matching RPL2 or RPL3 file, RPL4 adds four bytes per
file and 7,776 bytes per probe, plus 15,552 bytes per probe for scenes with
emitters. The GPU output reuses the link reflection scratch space. It
needs one slot per texel without emission and two with it. Each slot
beyond the patch count costs 16 extra bytes. Depth needs no extra scratch.


Polished bakes use the RPL5 bounds prefix with magic `RPL7`. In the RPL4
payload, bit 0 selects emission, bit 1 selects weighted hits and bits 8–15
hold the polished face size. The original three levels stay unchanged.

The two new levels add `12 × (side + 2)²` texels per probe, ordered by
probe, roughness and face. After the original data come their sky counts
(one byte each), optional RGB9E5 emission, then a table of 32-bit record
offsets with one extra end offset. Each 32-bit record stores a patch index
in its low half and the number of hits in its high half. Repeated hits are
counted together. Misses have no record. Each texel still divides its
weighted sum by 64. File size depends on how many different surfaces the
samples see. The earlier `RPL6` format stores 64 indices per texel before
the sky counts and emission. It still loads without rebaking.

A material-aware bake reuses RPL5 if no polished levels are needed and
RPL7 if all levels are present. Otherwise it writes RPL8. Bits 16–31 of
the flags word contain two bits per probe, starting with probe zero.
The low bit marks 0.05 and the high bit marks 0.20. Only 0, 2 and 3 are
valid pairs. The sky, color and hit arrays contain just the marked levels
in probe order. The loader validates the mask and builds prefix offsets
so staggered updates can skip absent levels.

Each extra texel needs one GPU scratch slot. With atlas filtering, each
polished level occupies two rows of three guarded faces below the broad
levels. The atlas grows to `max(108, 3 × (side + 2))` pixels wide and adds
`2 × (side + 2)` pixels in height per stored polished level. It uses eight bytes per pixel.
The baker bins visible emitter flux by solid angle before filtering. The
atlas combines that emission with the relit values at the current gain.
