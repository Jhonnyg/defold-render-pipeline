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

## Choosing a GI profile

Start with **High** and **Auto**. Open **F1 → Surface GI** and click
**GI quality** to cycle profiles while playing. The **Quality** selector
at the top of the panel controls the entire renderer separately.

| GI quality | Diffuse bounces | Auto reflections with a probe bake |
| --- | ---: | --- |
| Standard | 2 | Relightable probes only. Try this first when frame time is limited. |
| High | 4 | Probes plus half-resolution screen-space reflections for visible details. |
| Ultra | 4 | High with an extra background layer and softer edges around moving objects. |

All three use adaptive receivers, spatial and temporal smoothing, and
reuse lighting while the scene is still. Configure just the choices you
want to persist in the existing `[drp]` section of `game.project`.

```ini
[drp]
gi_profile = high
gi_reflections = auto
```

**Reflections** appears when the project has a reflection file. **Auto**
follows the table. **Off**, **Probes** and **Hybrid** override that choice
across quality changes. The footer shows what is running. Use **R** next
to a control to restore its startup value. F1 changes last for this session.

### Enable reflections

In Lightbaker, open the `.surfacegi` file, select **Bake Reflections**
and leave **Follow GI Quality** checked. Start at 32 pixels per polished
face. For one room you can leave the probe list empty. For a larger interior,
add boxes for the individual rooms. Choose **Bake and Enable Surface GI
in DRP** to generate and connect the matching `.giz` and `.rpl` files.
Changing GI quality never resizes the bake. Try 64 pixels and rebake
if smooth materials need sharper off-screen detail.

Without a probe bake the project uses diffuse GI alone. A missing or
mismatched probe file leaves diffuse GI active and reports the error.
**Off** releases reflection render targets. The probe data and any allocated
graph storage stay resident for the next switch. To omit that data, uncheck
**Bake Reflections** and run **Bake and Enable** again.

### Change settings in a game

A script can use the same controls as the panel. For example, switch to
Standard and let the profile select reflections.

```lua
local function set_gi(id, value)
    msg.post("@render:", "drp_debug_command", {
        command = "set_control", id = "gi." .. id, value = value
    })
end

set_gi("profile", "standard")
set_gi("reflections", "auto") -- Only for a project with a reflection bake.
```

| Panel control | Project setting | Runtime ID | Default |
| --- | --- | --- | --- |
| GI quality | `gi_profile` | `gi.profile` | `high` |
| Reflections | `gi_reflections` | `gi.reflections` | `auto` |
| Diffuse bounce | `gi_enabled` | `gi.enabled` | On |
| Bounce strength | `gi_strength` | `gi.strength` | 1 |
| Sky and fixed lights | `gi_base` | `gi.base` | 1 |
| Light group A | `gi_group_a` | `gi.a` | 1 |
| Light group B | `gi_group_b` | `gi.b` | 1 |
| Emissive bounce | `gi_emission_bounce` | `gi.emission_bounce` | On |
| Object bounce | `gi_object_bounce` | `gi.reflect` | On |
| Object occlusion | `gi_object_occlusion` | `gi.block` | On |

Group sliders display the short names from Lightbaker. The IDs stay the
same when you rename a light group. Use 0 or 1 for project switches and
Lua booleans for runtime switches. All four intensity sliders range from
0 to 8. Turning off diffuse bounce preserves shadows, direct lighting and
the reflection choice.

### GPU memory

The **Surface GI** footer shows estimated usage and the current target in
MiB. Standard targets 240 MiB, High 256 MiB and Ultra 272 MiB. These are
planning targets for desktop scenes around 1080p. Going over budget leaves
your settings intact. Larger bakes and higher resolutions need more memory.
See [GPU memory budgets](../../../docs/GI_MEMORY.md) for measurements,
how to check your own scene and which settings save the most memory.

#### Standard memory option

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
buffer have world-space shadow maps. These maps cover the bake regardless
of camera position. The geometry and the set of baked light groups stay fixed.

Enable [Forward+ shadows](../shadows/README.md) to add direct shadows from
more lights. For a registered sun or spot, the visible surface uses its
atlas entry once. The bounce calculation still uses the world maps. Lights
submitted with `drp.set_clustered_lights()` contribute direct lighting only.
The combined path needs 10 fragment texture slots, or 11 with a probe path.
If the reported limit is lower, DRP keeps GI and skips the extra atlases.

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

The debug views `gi.direct`, `gi.indirect` and `gi.coverage` isolate the direct
light, bounce and vertex bindings. Scene debug views bypass post-processing.
Use the normal Scene view for comparisons with HDR and ambient occlusion.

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

All three profiles use vertex lighting on small, well-supported triangles
and look up the nearby surface patches on larger triangles. The cutoff is
one patch spacing. If the bake lacks edge hints, DRP uses the surface lookup.
See [lighting updates](EXPERIMENTS.md) for the cache rules and optional
selective updates for moving lights.

Choose **GI receivers** (`gi.receivers`) to see which path each pixel uses.

| Color | Meaning |
| --- | --- |
| Green | Surface lookup succeeded, including mixed regions. |
| Yellow | Adaptive vertex lighting skipped the lookup. |
| Blue | Vertex lighting was available without a successful surface lookup. |
| Red | No usable static lighting binding at this pixel. Moving objects can still receive light through proxies. |

Use **GI bindings** (`gi.coverage`) to inspect the vertex bindings alone.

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

Set `drp.gi_object_bounce` or `drp.gi_object_occlusion` to 0 to disable bounce or indirect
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
