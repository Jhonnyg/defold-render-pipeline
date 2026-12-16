# Surface GI

For a working example, start with [Gallery](../../../examples/gallery/README.md).
It uses the native Lightbaker DGI4 format with 128 links per patch.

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

The default preset activates this feature only when the path is set. Use
`/drp/drp.render` and the DRP native bridge on a device with compute, storage
buffers and float targets. A load failure logs the bake path and reason.
Check the resource path and rebuild stale data in Lightbaker.

## Changing the light

Moving the live sun or a spotlight changes both direct light and one diffuse
bounce. The first directional light and first spotlight in the engine light
buffer have shadow maps. Other live lights contribute without shadow maps.
The geometry and the set of baked light groups stay fixed.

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

The debug views `gi.direct`, `gi.indirect` and `gi.coverage` isolate the direct
light, bounce and vertex bindings. Scene debug views bypass post-processing.
Use the normal Scene view for comparisons with HDR and ambient occlusion.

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
vertices, prebound meshes and older DGI4 bakes without edge hints keep the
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
