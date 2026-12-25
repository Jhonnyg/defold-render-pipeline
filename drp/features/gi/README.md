# Surface GI

Try the [Cornell box](../../../examples/cornell/README.md) with one adjustable
lamp or [Gallery](../../../examples/gallery/README.md) with live sunlight and
moving balls. Both use the native Lightbaker DGI4 format with up to 128 links
per patch.

## Connect a collection

Install DRP and Lightbaker and fetch both libraries. Use the assembled
Lightbaker ZIP with a matching plugin and host tool. Its source archive
does not include the executable.

1. Select the static models in your source collection. In **Surface GI**,
   create the setup if needed and choose **Bake Only Selected Models**.
   Exclude moving models. Keep the sun live and assign fixed point and
   spot lights to baked groups.
2. Right-click the `.surfacegi` file and choose **Preview Surface GI Setup**.
   Check the model paths and light groups, then **Bake and Enable Surface
   GI in DRP**. This switches the bootstrap collection and renderer, adds
   the `.giz` resource and sets `drp.gi_path`. Build the project normally.
3. Continue editing the original collection. Use **Check Surface GI Bake**
   after changes and **Bake Surface GI** to refresh stale data. Normal
   builds do not automatically rebake. Use **Restore Previous Project
   Settings** before deleting generated files or connecting another room.

For command-line builds with a generated `drp.settings` overlay instead,
pass it to Bob with `--settings`. An enabled project already has those
settings. Use medium, high or ultra for surface GI.

The default preset activates this feature only when the path is set.
Use the DRP native bridge on a device with compute, storage buffers and float
targets. A load failure logs the reason. Check the resource path and rebuild
stale data in Lightbaker.

The standard `/drp/drp.render` includes the optional L1 shaders. To omit
them, select `/drp/surface_gi.render` after enabling GI. Both renderers
support the same surface bakes, shadows, moving objects and debug controls.
If a volume path is set on the smaller renderer, the diagnostics report
`volume_reason` and the surface solve continues. For clustered lighting
without GI, clear `drp.gi_path` and select `/drp/clustered.render`.

If you copied an earlier DRP render file, refresh its GI resources from the
matching stock renderer. The two shadow maps now share the three
`drp_gi_depth_*` materials. The groups dispatch clears the proxy count at
binding 9 before compaction. Remove the old `drp_gi_spot_*` materials and
`drp_gi_reset` compute registration from custom lists.

## Choosing a GI profile

Set a startup profile in `game.project`, or pass
`--config=drp.gi_profile=high` when launching the game. This setting is
independent of the renderer's quality level.

```ini
[drp]
gi_profile = high
```

| Profile | Diffuse bounces | Reflections when enabled | Suggested polished face size |
| --- | ---: | --- | ---: |
| `standard` | 2 | Relightable probes only, with half-resolution rough reflections | 32 px |
| `high` | 4 | Probes and half-resolution screen-space reflections (SSR) | 32 px |
| `ultra` | 4 | High with a second layer behind moving objects and edge feathering | 64 px |

For reflections, enable **Bake Reflections** in Lightbaker's `.surfacegi`
settings and bake and enable the collection. **Polished Face Size** is
baked into the probe file. Switching profiles reuses that file, so you can
try Ultra at 32 px without rebaking. Diffuse-only projects stay diffuse-only.

All three profiles default to adaptive receivers, multi-scale adaptive
smoothing, patch history and automatic reuse of stationary lighting.
Explicit filter and update settings still apply. The profile sets the initial
bounce count, reflection mode, rough resolution and SSR layer settings.
Omit `gi_profile` to configure these individually. An unrecognized name
also preserves the existing settings. Check the GI diagnostics field
`profile` for the chosen name or `custom`.

### Standard memory option

Standard draws the geometry once. It shades polished surfaces at full
resolution. Where the baked surface has enough support and roughness is
at least 0.56, it evaluates probes at half width and height and reconstructs
the result at full resolution. It skips the screen trace, hit filter and
background pass. The three color targets, depth and half-size reflection
target use about 43.5 MiB at 1080p. Check `probe_pass_bytes` in GI diagnostics.

Set `drp.gi_probe_half=0` for full-resolution forward probes without those
targets. This saves memory and can be faster in small scenes. Standard also
uses forward shading if the atlas, three color attachments, sampleable
depth or fullscreen pass are unavailable, or volume models are active.

## Changing the light

Moving the live sun or a spotlight changes both direct and indirect light.
The first directional light and first spotlight in the engine light
buffer have shadow maps. Other live lights contribute without shadow maps.
The geometry and the set of baked light groups stay fixed.

Use **Diffuse bounces** in the GI panel or set `drp.gi_bounces` to 1–4.
Without a profile the default is 1. Try 2 or 3 for interiors where sunlight only reaches the
ceiling after reflecting off several surfaces. Existing bakes work unchanged.

Each extra bounce reflects the previous total indirect light using the patch's
average diffuse color and gathers it again through the same links. The original
live sources and the baked first bounce from fixed lights enter each total
once. This costs one extra reflection, group reduction and gather per step.
The solver reuses the patch buffers and finishes in the current frame.
It keeps the baked visibility between patches, so moving a wall still
requires a new bake. The bounce count only controls diffuse transport.

Adjust the three fixed groups together from a game script. Each message
replaces the previous override. Gains are clamped to 0–8 and omitted values
use the profile defaults.

```lua
msg.post("@render:", "gi_lighting", { base = 1, a = 0.5, b = 2 })
-- Restore all three defaults.
msg.post("@render:", "gi_lighting", {})
```

Set `drp.gi_enabled = 0` to compare the scene with diffuse bounce disabled.
This preserves the live shadows and the fixed direct lighting. The compute
passes still run to reconstruct that lighting. Use `drp.gi_strength` to scale
bounce and `drp.gi_filter = 1` to smooth neighboring patches. The default
surface lookup blends up to nine patches and falls back to interpolated
vertex lighting. Set `drp.gi_surface = 0` to inspect the vertex result.

With **Smooth patches** enabled, turn on **Adaptive smoothing**
(`drp.gi_adaptive_filter = 1`) to try a wider diffuse filter on noisy surfaces.
It compares opposite patch pairs to distinguish a smooth gradient from a local
spike. It follows the baked neighbours for up to three steps and reduces the
weight at bends. It can soften small details. The option defaults to off and
works with existing bakes. **Adaptive receivers** controls a separate choice
between vertex and fragment shading.

Two experimental controls operate on the filtered diffuse patch values.
Both default to off, require **Smooth patches**, and work with existing bakes.

- **Multi-scale smoothing** (`drp.gi_multiscale = 1`) adds two passes at
  strides of two and four patches. Opposite samples share one weight.
  Missing neighbours, bends and large lighting changes along either path
  restrict smoothing. Check for loss of detail near contact shadows.
- **Patch history** (`drp.gi_temporal = 1`) blends up to 56% of the previous
  result by patch ID. The weight falls to zero for a 12% relative RGB change.
  A nearby registered proxy invalidates history on arrival and departure.
  Changing the solve settings or skipping the filter reseeds history.
  Moving the camera alone preserves it. This is a per-frame blend, so the
  same response takes longer in seconds at low frame rates.

The first use reserves 32 bytes per patch at storage binding 2:12 until the
graph is released. With both controls on, the last spatial pass also applies
history. Neither setting changes the link count, raw vertex fallback, direct
lighting, volume projection or glossy filter. If allocation fails, the
renderer retains the original smoothing pass. Custom renderers need the
`drp_gi_denoise` compute resource from `drp.render`.

The debug views `gi.direct`, `gi.indirect` and `gi.coverage` isolate the direct
light, bounce and vertex bindings. Scene debug views bypass post-processing.
Use the normal Scene view for comparisons with HDR and ambient occlusion.

## Experimental rough reflections

Set `drp.gi_specular = 1` to enable the Gallery experiment. Other projects
default to reflections off. Use **Surface receivers**. **Rough reflections**
shows indirect specular before AO with a 16× gain. In Scene the reflection
replaces ambient specular on bound surfaces. Direct highlights retain
their glTF shading.

With reflections off, surface receivers use a diffuse-only shader. Projects
using a separate irradiance volume keep their volume shaders. Launch without
a probe file and with `drp.gi_specular = 0` to save 32 bytes per patch. The
first switch to reflections allocates those two vectors per patch and keeps
them until unload. An allocation failure leaves diffuse GI active. Check
`reflection_storage_error` and switch off and on to retry. Configured probe
files and their working storage stay resident even when reflections are off.

The gather reweights each cosine-weighted link with GGX for the current
camera. It includes live and fixed outgoing light. The three evaluations
at 0.40, 0.60 and 0.84 share the link, light and Fresnel calculation.
The shader interpolates between the two adjacent levels per pixel based
on material roughness, clamping at the endpoints. `drp.gi_roughness` sets
an optional override (zero uses the material). `drp.gi_ramp = 1` tests a
0.40–0.84 gradient between world Z = −1 and +3 m.

DGI4 uses directions between patch centers. With a DGI5 bake, **Baked
directions** uses the actual transfer rays or their weighted mean where
the baker combined hits. To compare on the same bake, set
`drp.gi_directions = 0` for centers. Turning it off leaves the direction
table resident. DGI5 adds 256 bytes per patch. Both formats keep 128
links and identical diffuse weights.

The filter uses a 5×5 neighborhood on connected surfaces, weights taps by
normal agreement and stretches the kernel along the projected view. The
diffuse filter stays unchanged. Vertex fallback uses unfiltered results.
Each RGB triplet occupies one shared-exponent word. The fourth word holds
the projected view direction. Filtering reuses centroid slots after gather.
The experiment reserves two extra four-float vectors per patch even when
reflections are off.

This older link method integrates a single reflection of diffuse surfaces
with a dielectric Fresnel term of 0.04 per ray. For metal receivers, the
shader approximates tint using the ratio of integrated material and
dielectric responses. Unbound objects, the sky and moving balls do not
appear in link reflections.

### Material response

[Material Studio](../../../examples/materials/README.md) compares porcelain,
silver and gold at five roughness values. The probe and screen paths use
Defold's linear glTF reflectance at normal incidence. The pixel shader
evaluates a single-scattering GGX approximation at the receiver's view
angle and roughness. The same RGB response weights a probe or a screen hit.
The dielectric fraction left after reflection scales ambient diffuse,
fixed diffuse and surface bounce. Defold already applies metalness to
diffuse colour and evaluates the live direct lights with Fresnel.

The probe bake and diffuse transport graph are unchanged. This split
applies at shading time with reflections enabled. It does not simulate
additional specular paths through the scene. The traditional 4% tables
remain in the probe file for compatibility with older readers. To check
the shader fit against numerical GGX integration, run the following
command from the repository root.

    blender -b --factory-startup --disable-autoexec --python-exit-code 1 --python tools/reflections/fit_response.py

### Curved surfaces

The Gallery bake uses the native baker's experimental smooth bindings.
To reproduce it, set `gi_smooth_curves = 1` under `[drp]` before baking
with Lightbaker. This setting works independently of `gi_prebind`.
The vertex pass recognizes a curve tag in the hashed binding and interpolates
up to four nearby patches instead of crossing planar stencil boundaries.
The three settings below change only these tagged vertices. Existing bakes,
legacy prebound meshes and flat geometry use the original patch response.

| `drp.gi_reconstruction` | How the reflection is reconstructed |
| --- | --- |
| 0 | Blend the patch results at each vertex. |
| 1 | Gather the same links with the vertex normal and view. Estimate how fast GGX changes with the normal, then correct the interpolated result with the pixel shading normal. The luminance correction is limited to ±50%. |
| 2 | Group light into eight world octants. Interpolate RGB energy and first directional moments, then evaluate the broadened lobes with the pixel normal, view and roughness. |

Both new methods revisit as many as 4 × 128 links per tagged vertex.
The filter reuses patch centers, so the gather also keeps a compact center
offset in the spare alpha channel of fixed direct light. The comparison
shader shares twelve extra four-component interpolants between the two
experiments. There is no separate lobe buffer. Dense curved meshes can
still cost substantial vertex work. The default outside Gallery is mode 0.

### Gallery reflection probes

For this comparison add a baked RPB1 file to project custom resources,
set `drp.gi_probe_path` to its absolute resource path and enable rough
reflections. Modes 3 and 5 use the local layout without and with projection.
Modes 6 and 4 do the same for the room layout. Missing configuration falls
back to normal correction. Missing or invalid probe files log a warning and fall back to links.

The shader reflects the camera ray about the shading normal. With projection,
it intersects the room box and looks up the direction from the capture point
to that intersection. It blends overlapping probes by XZ position. Three
GGX-filtered levels use the same roughness range as the link experiment.
The shader interpolates radiance before applying the material response.
The 0.40 lobe limits sharpness on smoother materials, even at roughness
0.05. Projection cannot recover occluded geometry.

The probe bake contains sunlight alone for comparisons with all fixed gains
at zero, and sunlight plus the authored fixed lighting for normal play.
Individual light changes do not update this capture. The probe path skips
the view-dependent link gather. The existing diffuse solve remains active.

### Relightable probes

Use a [relightable probe file](../../../tools/reflections/README.md) in place of RPB1
to use the current light at each reflected patch. This uses the same modes
and box projection. After the source pass, a compute dispatch averages
outgoing radiance from the visible patches for each texel, before filtering
reuses the patch buffer. Fixed lighting enters once via the outgoing field.
The view-dependent link gather and all screen passes stay off. Modes 3–6
select dedicated rigid and skinned receivers that omit screen samplers
and link interpolants. The volume-specific model material remains separate.

For polished materials, the optional [RPL7 bake](../../../tools/reflections/README.md#polished-surfaces)
adds roughness 0.05 and 0.20. These two levels are sampled at full screen
resolution and blend into the existing 0.40 level. The atlas filters the
polished levels alongside the broad ones. Without an atlas, the shader
filters the same values manually. Older RPL6 files use the same path.
Rebake to store repeated patch hits as counts and reduce relighting work.
Depth correction checks how closely the probe hit lines up with the
receiver's reflected ray. If the hit is unreliable, local diffuse light
limits the highlight. At grazing angles, the shader also fades finite hits
below the receiver's tangent plane. This uses the existing depth moments
and leaves clear sky alone. Thin features can still lose highlights.

The [optional capture fit](../../../tools/reflections/README.md#fit-captures-to-glossy-surfaces)
moves probe eyes closer to visible glossy surfaces during baking. It
keeps the original box boundaries and works with the same runtime.

The optional [material-aware bake](../../../tools/reflections/README.md#choose-levels-from-the-materials)
can omit either the sharpest level or both levels per probe. Mixed layouts
use RPL8. This reduces storage and relighting work. Moving objects and
runtime overrides still sample the available levels. Keep both levels
when polished objects can move outside the authored glossy regions.

RPL2 adds a filtered sky visibility count. Set the three linear
`drp.gi_reflection_sky_red`, `green` and `blue` components as shown in the
[probe guide](../../../tools/reflections/README.md#match-the-sky). RPL1
files remain compatible and keep their original black sky.

With RPL2 and later, the projected modes (4 and 5) use the local incoming light
on rough, bound surfaces. The lookup direction shifts toward the shading
normal as the reflection broadens. From roughness 0.40 to 1.0, a smooth
blend replaces the probe's surface contribution with the receiver's
irradiance divided by pi, before multiplying by its diffuse color. This
approximates a broad reflection without a second gather. The probe still
supplies the reflected sky. The relight pass stores its visibility in
the existing alpha channel so both estimates include the same sky once.

Set `drp.gi_probe_local=0` to compare with the original box projection.
Unprojected cubes, legacy captures and unbound moving objects keep the
probe-only lookup. The specular debug view uses the same patch smoothing
as the scene. The result still cannot show a moving object in a mirror.

RPL3 also captures [static emissive surfaces](../../../tools/reflections/README.md#reflect-glowing-surfaces).
The relight pass decodes their filtered colors alongside the patch light.
The receiver adds them once after the local blend. Use `drp.gi_probe_emission`
or the `probe_emission` field in `gi_lighting` for their shared gain (0–8,
default 1). This leaves diffuse GI, proxy emission and lamp groups unchanged.

RPL4 adds [depth correction](../../../tools/reflections/README.md#check-depth-correction).
In projected modes, `drp.gi_probe_depth` selects box projection alone (0),
depth correction (1), correction with visibility weighting (2), or selective
correction (3, default). In mode 2,
the shader reads static depth moments from the graph and tests the midpoint
of each narrow reflection path. It also checks the path to the estimated
emitter position. A probe cannot see behind its first hit. Overlapping
probes can help with that limitation. Moving geometry is absent from the
depth capture.

Mode 3 fades out the geometry correction between roughness 0.40 and 0.56.
It keeps the distance adjustment for nearby lamps even on rough surfaces.
The relight compute shader packs their mean direction and range into the
existing emission alpha channel. This saves an extra field lookup on each
receiver. The visibility checks in mode 2 remain available for comparison.

With selective correction in modes 5 and 9, a fullscreen pass copies the
relit faces into a small RGBA16F texture atlas. The GPU can then interpolate
each lobe with one filtered texture read. Guard texels keep neighboring
faces separate. Emissive probes include a row of decoded source directions
and ranges. The three broad levels cost 45.6 KiB per probe, or 106.3 KiB
with emitters. [Polished levels](../../../tools/reflections/README.md#polished-surfaces)
add four rows of guarded tiles per probe and can widen the atlas.
Set `drp.gi_probe_atlas=0` to compare against manual filtering. Missing
fullscreen support or failed atlas allocation also uses manual filtering.

### Half-resolution SSR with local probes

Select `drp.gi_reconstruction=9` with rough reflections enabled and a
probe file. This mode combines the mode 5 fallback with a current-frame
screen trace. Specular hits fade out between roughness 0.24 and 0.50.
The shader blends the screen hit with the probe according to hit confidence,
then applies the receiving material's RGB response once at full resolution.

A screen hit samples direct diffuse light, the visible diffuse GI at the
hit and emission. Changing **Diffuse bounces** updates the reflected
surface too. The screen pass reads the existing lighting from the opaque
and masked draws, so it needs no extra texture or dispatch. Reflections
do not feed back into the trace.

The half-resolution passes reconstruct view depth from the opaque depth
attachment and the camera projection. The opaque scene color uses RGBA8
with a shared scale applied to the square root of linear RGB. This keeps
dim channels visible beside saturated emission. The final pass decodes
the color before adding reflections.
Two RGBA8 targets hold the screen source and the packed normal, visibility
and roughness. A nearest-sampled RGBA16F target stores the four shared-scale
radiance bytes and the three square-root encoded response bytes together.
Each half holds one radiance byte and six bits of the response. The
trace and first filter use half the viewport width and height, rounded up.
The final filter runs during composition, restores the original depth for
transparent draws and leaves HDR conversion to the usual tone mapper.

Both filters adapt their sample count to the projected width of the
reflection on the half-resolution image. A very sharp reflection uses
seven taps per axis. Wider reflections use up to 25. The last two taps
fade in together to keep transitions smooth as the camera moves. Rough
surfaces skip the screen trace. On the local atlas path, the reduced
rough pass can use a single lobe at roughness 0.84 and above when the
optional probe selection grid is inactive.
At 1080p these targets use 55.4 MiB including 32-bit depth, before
alignment. GI diagnostics report `half_ssr_bytes` and `probe_atlas_bytes`
separately from storage buffers.

RPL5 through RPL8 files include bounds for static primitives that could reflect
screen hits. The renderer releases the screen targets when none of these
boxes intersect the camera frustum. Textured roughness and unknown
material extensions count as potential reflectors. A roughness test,
registered or waiting actors, or an older bake keeps the pass eligible.
If you change materials at runtime, move baked geometry or use unregistered
moving reflectors, set `drp.gi_ssr_culling=0`. Rebuild the reflection file
after editing static geometry or roughness.

A missing fullscreen bridge, fewer than four color attachments, a failed
target allocation, or a separate irradiance volume model shader leaves
the local probes active. With no probes the renderer uses mode 1. The
default trace sees the foremost opaque or masked layer. Moving objects
disappear from screen reflections when they leave the camera view.

#### Background behind moving objects

In mode 9, set `drp.gi_ssr_layers=1` at startup to recover reflections
that would otherwise drop to a probe behind a moving silhouette. Assign
`/drp/materials/clustered_moving.material` to rigid opaque movers. Skinned
draws already run after the background capture. Ordinary opaque and masked
draws go into the background, including any untagged rigid movers.

The renderer saves the static light and depth at half width and height
before drawing the movers. It reuses the blur target until the trace
finishes. This adds a fullscreen copy and a render pass boundary. Each
mesh is drawn once in the camera pass. If a screen hit has low confidence
and the stored background is farther away, the trace retries against that
background. It cannot recover one moving object hidden by another, or
geometry outside the screen. If the copy is unavailable the trace keeps
the front layer.

`drp.gi_ssr_feather` softens the transition to probes near missing hits.
It follows `drp.gi_ssr_layers` by default. Set it to `0` to keep narrow
reflection details sharp, or enable it independently with `1`. The GI
diagnostics expose `ssr_layers` and `ssr_feather`. Neither option stores
reflection history.

### Optional reduced-resolution rough reflections

Use reconstruction mode 9, the selective depth atlas (`drp.gi_probe_depth=3`)
and an RPL4 through RPL8 bake. Choose `drp.gi_rough_resolution` at startup.

| Value | Distant probe sampling on fully supported receivers |
| --- | --- |
| `off` (default) | Full resolution. |
| `half` | One lookup per 2×2 block at roughness 0.56 or higher. |
| `quarter` | One lookup per 4×4 block at roughness 0.56 or higher. |
| `adaptive` | Use 2×2 from 0.56 and 4×4 from 0.80, based on the stored material roughness. |

An explicit value overrides the older `drp.gi_half_rough=1` setting. An
unrecognized value selects `off`. All modes retain the same polished
screen trace, local irradiance, probe weights and view-dependent BRDF.

When polished receivers need screen-space reflections, the opaque pass
defers distant probe lighting on eligible rough surfaces. Once the blur
has consumed the screen-space ray hits, the rough pass reuses that
half-width, half-height target. The quarter grid occupies one quadrant.
Adaptive sampling fills the remaining quadrants only for the finer grid.
Changing the sampling rate leaves the screen memory budget unchanged.

The resolve checks four neighbors against the receiver plane, normal and
roughness. Thin features with insufficient support can fall back to a
full-resolution lookup. With no glossy receivers in view, a specialized
forward shader samples the atlas at full resolution and skips the screen
targets. An unavailable atlas or incompatible depth mode keeps the original
probe or hybrid path.

At roughness 0.84 and above the forward atlas shader uses only the
broadest baked reflection. It looks up the emitter direction once per
pixel and applies each probe's own distance correction. Surface and sky
lighting still use each box's projection. This shortcut applies when
the probe selection grid is off. The reduced-resolution passes keep
their existing sampling path.

To compare probe selection, set `drp.gi_probe_selection = 1` with these
reduced-resolution modes. At load time, the renderer builds a 128 × 128
grid over the local boxes in world XZ. Each cell stores up to two probe
indices and four normalized blend values. Overlaps with more than two
boxes, narrow fades and partially covered cells use the original box
calculation. This also applies when the forward pass skips the screen
trace. Projection, lighting and visibility still use the current receiver.
The grid adds 128 KiB plus 16 bytes to the graph buffer and needs no
rebake. Leave it off by default. With two to four probes it can cost as
much as evaluating the boxes. `selection_cells` counts cached cells,
independent of how many pixels actually use them.

GI diagnostics report the active `rough_resolution`, `half_ssr` and
`atlas_only`. The legacy `half_rough` flag is true for the uniform half
rate. `half_ssr_bytes` includes the shared capture, hit and blur targets.
`probe_atlas_bytes` is separate.

### Reusing surface lighting

Use `drp.gi_updates = auto` to reuse the last surface solution while the
camera moves through a scene with steady lighting. The default `always`
solves every frame. This setting is read when loading the GI package.
Existing bakes work with all three modes. The dedicated diffuse gather runs
on every bounce except the last one when using view-dependent link reflections.
It requires no selection buffer. Relit probes and SSR continue to use their
own reflection passes. For custom renderers, add the `drp_gi_diffuse`
compute resource from the stock renderer and include `drp_gi_update` for
`auto` and `selective`.

In `auto`, the GPU compares the active native lights with the last frame
before evaluating surface lighting. Changes to a light, fixed group, sky,
registered proxy or solver setting refresh the whole graph in the same
frame. The first frame always solves. On unchanged frames the compute
passes still dispatch, but skip source lighting, bounce propagation, proxy
lighting and probe relighting. Patch history continues to settle. Shadow
maps, direct shading, screen traces and the final reflection lookup stay
live as the camera moves.

The comparison uses 4,100 extra bytes in the compaction buffer for up to
64 native lights. It requires no GPU readback. With `auto`, DRP schedules
the full probe range and lets the GPU decide whether to reuse it, overriding
`drp.gi_probe_updates`. The GI diagnostics report `updates`, `snapshot_bytes`
and `update_reason`. A reason of `check lights` means the CPU found no
changes. It does not report the outcome of the GPU comparison.

Use `always` if a shadow caster can change without moving a registered
proxy. Examples include an animated mask or a rotating mesh whose bounding
sphere stays fixed. Alternatively, signal each such change in the same frame
with `msg.post("@render:", "gi_probe_dirty")`. This also refreshes surface
lighting when there are no probes. Moving baked walls still requires a rebake.

View-dependent link reflections, L1 volumes, skinned proxies, proxy overflow
and probe test modes force full transfer. A moving light or ball can also
trigger a full solve every frame. In those cases expect little benefit.

### Selective updates for moving lights and proxies

Set `drp.gi_updates = selective` to try this with the existing 128-link bake.
It includes the stationary reuse and invalidation rules of `auto`. On load
DRP allocates another storage buffer at set 2, binding 13. It costs
`4 * (2 + 9 * patches + 10 * groups + ceil(occupied_links / 2))` bytes for
four bounces. DRP measures occupied links during upload, discarding verified
zero padding. Two patch IDs fit in one word, even across group boundaries.
Each history sample uses two words for three channels with 12 fraction bits
and the original float exponent. A zero threshold stores full floats and
adds `16 * (patches + groups)` bytes. Diagnostics report `selection_bytes`,
`selection_error` and `threshold`.
If the buffer cannot be allocated, DRP falls back to `auto`.
Custom renderers also need the `invert`, `changed`, `scatter` and
`selective` compute resources from the stock GI renderer.

The first solve builds a reverse index from each source group to every
patch it lights. On subsequent local changes the GPU compares the outgoing
linear RGB of each group with its last accepted value for that bounce.
When any channel changes by more than `drp.gi_threshold` (default
`0.0001`, range 0 to 0.01), all rows using that group gather again.
Other groups retain their accepted value so gradual changes accumulate.
The cutoff applies to source radiance, not final pixel error. Set it to
zero to propagate every nonzero change with full-precision history.

When more than roughly one eighth of groups change, the shader skips
marking and gathers all rows from the accepted values. A sun change,
a changed light count, an invalidation or the first stationary frame
after local motion refreshes the solution without the cutoff. Filters
and reflections still run on moving frames. Local changes in large
scenes benefit most. Try `auto` first on small or tightly connected graphs.

### Reusing only a relit probe atlas

The following settings apply with `drp.gi_updates = always`.
`drp.gi_probe_updates` controls how often modes 5 and 9 rebuild the
depth-aware reflection atlas. The default `always` refreshes every probe
each frame. With `dirty`, a camera pan alone reuses the atlas. Diffuse
transfer, shadows, screen traces and view-dependent shading stay live.
No new bake or history texture is required.

DRP tracks fixed group gains, reflected sky, registered proxy spheres
and their emission. **Games using reuse must also signal changes to
native lights and other shadow casters.** The render script cannot see
all inputs to the GPU light buffer. For example, after changing a
light's transform, color or intensity, send this in the same frame.

```lua
msg.post("@render:", "gi_probe_dirty")
```

For continuous motion such as a sun drag, send
`msg.post("@render:", "gi_probe_dirty", { continuous = true })`
on every changed frame. With `dirty` both messages refresh all probes.
The experimental `staggered` setting alternates halves during continuous
motion, including proxy motion. The other half can lag one frame and
catches up on the first stationary frame. Use a regular notification
for a jump or switch. Keep `always` if changes cannot be tracked.

Both reuse modes start with a complete refresh and rebuild after leaving
the atlas path. Non-atlas paths, L1 volumes and overflow proxies retain
full updates. Check `probe_updates` and `probes_refreshed` in the GI
diagnostics. The latter counts probes scheduled in the current frame.

### Screen-space reflections

Enable rough reflections and set `drp.gi_reconstruction` to 7 for screen
traces alone or 8 for hybrid. The experimental GI materials require ten
textures per stage. The first draw stores outgoing diffuse light, emission
and linear view depth. The next traces the mirror direction against that
depth. Two filter passes use the receiver plane to avoid blurring across
silhouettes. The last runs as part of normal shading.

Screen traces see only the front layer of opaque and masked geometry.
Hybrid blends low-confidence hits into normal-aware surface transfer,
fading the screen contribution out between roughness 0.24 and 0.56.
Pure screen mode leaves misses black. Both use the current frame only.
If the three viewport targets cannot be created, the renderer uses links
and retries after a resize. Use `gi.specular` to isolate the reflected
light. Its display gain defaults to 16 and follows `drp.gi_specular_gain`.

## Prebound static vertices (experimental)

Set `gi_prebind = 1` under `[drp]` in `game.project` before using **Bake and
Enable Surface GI in DRP** with a matching Lightbaker plugin and native baker.
For each supported static placement, Lightbaker puts the receiver row and
edge or curve hint into the second UV set of a generated mesh. Authored UV1
is reserved by default. Only list a component in `gi_prebind_uv1` if you
know that UV1 is unused, for example `gi_prebind_uv1 = /gallery#model`.
Use comma-separated component paths for multiple placements.

DRP checks the row bounds and a compact signature of the bake, row, hint,
quantized world position and normal. A missing or mismatched binding falls
back to the spatial index. The signature is a runtime guard. Rebake when
editing the scene and use Lightbaker's `--check` to verify freshness.
Moving a static mesh does not update the lighting baked into the scene.
Use the moving model support below for dynamic receivers.

Select **GI lookup** (`gi.prebound`) to see the lookup at one vertex per
triangle. Green means a prebound row, blue means a spatial match and pink
means no static row. A pink actor can still receive dynamic GI. This view
is independent of the per-pixel reconstruction shown in **GI receivers**.

Launch with `--config=drp.gi_prebind=0` to force spatial lookup on the
same bake. This experiment retains the spatial index and adds per-placement
mesh copies. Older mesh-only packages still require their matching meshes
and cannot switch to spatial lookup.

## Adaptive receivers

Full surface reconstruction is the default. To try the cheaper path for small
triangles, turn on **Adaptive receivers** in the **Surface GI** tab or add
these entries to the existing `[drp]` section of `game.project`.

```ini
gi_adaptive = 1
gi_edge_limit = 1
```

**Max edge (cells)** compares the longest edge touching each vertex with the
patch spacing recorded by Lightbaker. At 1, all those edges must fit within
one cell. Fully supported regions use interpolated vertex lighting and skip
the per-pixel patch lookup. Mixed regions still look up patches and blend
toward vertex lighting at eligible vertices. Increasing the limit can save
work but can also flatten shading. The slider steps by 1/32 of a cell up to
127/32. Zero disables the shortcut.

This setting requires **Surface receivers**. Large triangles without eligible
vertices, legacy prebound meshes and older DGI4 bakes without edge hints keep the
regular surface lookup. An unbound vertex cannot qualify for the shortcut.
If the lookup itself fails, the renderer uses whatever vertex lighting is
available. No extra bake or GPU buffer is required to switch modes.

Choose **GI receivers** (`gi.receivers`) to see which path each pixel uses.

| Color | Meaning |
| --- | --- |
| Green | Surface lookup succeeded, including mixed regions. |
| Yellow | Adaptive vertex lighting skipped the lookup. |
| Blue | Vertex lighting was available without a successful surface lookup. |
| Red | No usable static lighting binding at this pixel. Moving objects can still receive light through proxies. |

Use **GI bindings** (`gi.coverage`) to inspect the vertex bindings alone.
The runtime controls are `gi.adaptive` and `gi.edge_limit`. In a render script,
`pipeline.get_feature_diagnostics("gi")` reports the effective `adaptive`
setting, the chosen `edge_limit` and whether the bake has `edge_hints`.

## Moving models

Keep moving models out of the static bake. Attach a script like this to a
game object with an opaque model. Each object receives light from the room
and can reflect or block some of that light on nearby surfaces.

```lua
local gi = require("drp.gi")

function init(self)
    gi.register("#model", { albedo = vmath.vector3(0.7, 0.1, 0.05) })
end

function final(self)
    gi.unregister("#model")
end
```

Submit all poses once per frame from the active camera. Clear the registry
when unloading the collection. Scripts must share the same Lua state.

```lua
local gi = require("drp.gi")

function late_update(self, dt)
    self.slots, self.waiting = gi.update(go.get_world_position())
end

function final(self)
    gi.clear()
end
```

Each rigid model uses one sphere. The default center is the middle of
`model.get_aabb()` and the radius is half its longest side. Override
`center` and `radius` in game-object coordinates if the model component
has its own transform. The shader uses `albedo` (linear RGB, default 0.72)
for reflected light. Set it to match the model's color. Registering the
same component again replaces its settings.

The collection shares **eight spheres**. A higher `priority` wins first,
then larger apparent size from the camera. Active models get a 15% score
bonus to reduce swapping. `gi.update` returns the number of spheres used
and the number of models waiting. Waiting models can still cast and receive
live shadows, but lack their own bounced light and baked direct lighting.
They can appear black in deep shade.

Set `drp.gi_reflect` or `drp.gi_block` to 0 to disable reflection or indirect
occlusion. Both default to 1. In a script, send
`msg.post("@render:", "gi_lighting", { reflect = false, block = true })`
to isolate occlusion. This also resets any omitted light group overrides.
Direct shadows and light received by the moving model remain active.

With clustered lighting, static surfaces skip spheres beyond the baked
contact range. Each camera cluster stores a list of nearby spheres in one
32-bit word. An empty list skips the loop. If every active sphere overlaps
the cluster, the shader visits them in order without decoding indices.
Otherwise it visits only the listed spheres. Both paths apply the same
distance, facing and visibility checks.

The extra storage takes no slots from the light list. DRP allocates it on
first use and keeps it until resize or shutdown. If allocation fails,
receivers check all active spheres. Moving models always search all spheres
for their own lighting.

In Standard, High and Ultra, the opaque and masked capture shaders skip
disabled effects. The GI diagnostics report the size of the active lists in
`proxy_mask_bytes` and the selected capture variant in `receiver_effect`.
The `local` variant keeps lighting on the moving model and direct emission
on static surfaces when both switches are off.

When comparing moving objects, change these settings in the GI panel
or in the project file. In Defold builds that match command-line keys by
prefix, `--config=drp.gi_reflect=1` also overrides the project's
`gi_reflection_sky_*` values and can brighten every reflection.

### Moving emitters

Use linear RGB radiance for a glowing sphere. For example, register a
red sphere like the one in Gallery.

```lua
gi.register("#model", {
    albedo = vmath.vector3(0.76, 0.008, 0.003),
    emission = vmath.vector3(6, 0.024, 0.006),
})
```

Set the visible glow on the model material separately. The optional
`emission` defaults to black. It does not depend on the sun, the albedo
or an additional light component. Each active sphere follows its model.
For a rig, its spheres share the same radiance and fade with their weights.

Each frame the source pass computes the visible projected area of each
emitter at the eight samples on each patch. Contact depths approximate
visibility within the collection's contact range. The first hit uses the
same reconstruction as fixed diffuse light. The source material reflects
that light through the existing groups and 128 links. There is one extra
surface bounce, with no change to the bake and no feedback from earlier
frames. Moving receivers can also receive light directly from other
proxies. The proxies use approximate visibility and do not rewrite links,
cast full shadow maps or update baked reflection captures.

Set `drp.gi_emission_bounce = 0` or switch off **Emissive bounce** to keep
only the direct footprint from the emitter. **Moving emitters** isolates
the emitters and their lighting. **Emissive bounce** in the View menu
shows the reflected diffuse contribution alone with 8× display gain.

## Animated models

Use `/drp/features/gi/compat_skinned.material` on an opaque skinned glTF
model. Pass a table of spheres fitted to its joints. This example assumes
a model two units tall with joints named spine and head. Adjust the centers
and sizes in joint space for your skeleton.

```lua
local rig = {
    extent = 2,
    far = 1,
    bones = {
        { name = "spine", offset = vmath.vector3(), radius = 0.4, coarse = 0.5, reach = 1.3 },
        { name = "head", offset = vmath.vector3(), radius = 0.3, reach = 0.7 },
    },
}
gi.register("#model", { rig = rig, priority = 1 })
```

`extent` is the character height in model space. `rig.far` counts how many
leading spheres remain in the lower detail fit. Give each of those a
`coarse` radius to cover the missing limbs. `reach` controls how far a
joint lights the skin. The physical radius controls blocking. A rig needs
one to eight spheres. Its joints share one owner to avoid self-occlusion.

The full fit fades to the coarse fit between 3.75 and 7 character heights
from the camera. Override these distances with `near` and `far` in the
registration options. The registry reserves room for each selected model's
minimum fit before adding detailed limbs.

The **Surface GI** footer shows the number of proxy slots in use and how
many models are waiting. One rig can use several slots. The diagnostics
fields are `proxies`, `proxy_limit` and `waiting`. A warning or an overridden
effective value takes precedence in the footer.

## Limits

One static collection is supported. Use opaque or masked DRP materials or
conventional opaque glTF models. Moving objects use local approximations
and do not change the baked links between static surfaces. Transparent GI
and streaming are outside this version.

Use the original collection for a low-profile or compatibility build. The
generated collection omits lights that Lightbaker folded into the bake.
Switching to forward shading or failing to load the bake leaves those lights
out of the scene. The default renderer includes GI shader resources even
without a path. No GI buffers or shadow maps are allocated in that case.

## Optional L1 irradiance volume

A bounded grid can supply directional diffuse light to many moving rigid
models without adding a proxy per model. The registered proxies still
provide two-way interaction. The additional receivers read lighting only.
This is experimental. The [Gallery example](../../../tools/crowd/README.md)
builds the grid offline using Blender and an existing Lightbaker transfer bake.
The editor's regular Surface GI action produces the DGI4 bake only.

Include the matching visibility file alongside the GI bake in the project's
existing custom resources. Set the following options for the stock renderer.

```ini
[project]
custom_resources = /crowd/scene.giz,/crowd/visibility.bin

[drp]
gi_path = /crowd/scene.giz
gi_volume_path = /crowd/visibility.bin
gi_volume_models = 1
```

Omit `gi_volume_path` to skip all volume allocations and dispatches. A missing,
invalid or mismatched file reports `volume_reason` in the GI diagnostics and
leaves ordinary Surface GI active. Custom materials that declare the volume
buffers must select a non-volume variant when `pass.gi_volume_models` is absent.
The stock renderer does this automatically.

`gi_volume_models` defaults to 0. Enabling it lets conventional opaque
models sample at their object center with per-vertex normals. Bound vertices
and centered proxy owners keep their existing paths. Adaptive edge hints
remain available. Large models can benefit from per-pixel sampling in a
custom material using `volume_sample.glsl`. Blend its result with the original
lighting using its returned weight. The weight falls to zero outside the grid
or when every nearby site is blocked.

A scene feature can supply `pass.gi_daylight` during `configure_scene`.
Alternatively, provide a `volume` table in the existing `gi_lighting` message.
The message replaces all previous lighting overrides.

```lua
msg.post("@render:", "gi_lighting", {
    volume = {
        sky = vmath.vector4(0.5, 0.6, 0.8, 1),
        sun = vmath.vector4(0, 1, 0, 0),
        key = vmath.vector4(1, 1, 1, 0),
    }
})
```

Sky RGB is linear radiance scaled by the base gain. Its alpha controls the
directional lobe from uniform (0) to full (1). Sun XYZ is the unit direction
toward the sun. Key RGB multiplies indirect sunlight and W adds a world-space
normal offset for its shadow lookup. Optional `fill` RGB supplies constant
indirect light. Sun and fill W are reserved for scene hooks. Sky and fill
default to black, the key to neutral, and the sun to up. The directional
lobe uses the average visible direction, so a wide skylight can produce a
weaker response than integrating each visible direction independently.

- The standard layout keeps baked direct, indirect and outgoing groups and
  uses the supplied uniform sky only for rays that miss the geometry.
  Fixed lamps omitted from the live collection need a project-specific
  direct lighting function on moving models. Gallery demonstrates this in
  `fixtures.glsl`.
- The directional layout also stores textured surface reflectances and sky
  visibility. **Bake with zero sky when supplying live directional sky** so
  the two sources do not count the same energy twice. Fixed light groups
  are still added. Direct sunlight and the scene's light colors are unchanged.
- Projection runs after surface gather and before filtering. The renderer
  reserves set 2 bindings 10 and 11. Each grid point uses 516 static bytes
  and 80 dynamic bytes. The directional layout adds 68 bytes per patch.
  Each axis needs at least two points and the grid can contain at most
  65,535 points. Rebuild the visibility file after any change to the bake.
- L1 is the default when the grid is present. For comparisons send
  `gi_volume_mode` with integer `mode` 1 (proxies only), 2 (nearest visible
  patch), or 3 (L1). These modes cannot change the loaded layout.
