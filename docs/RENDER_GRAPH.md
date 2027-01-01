# Configuring the render pipeline

Configure the renderer when the render script starts. The preset still selects
the feature modules and their bundled materials. Use the same feature and
property names as the debug controls. A boolean sets the feature's `enabled`
property. Unknown properties and invalid values return an initialization error.

```lua
local drp = require("drp.drp")
assert(drp.initialize({
    quality = "medium",
    pipeline = {
        hdr = { enabled = true, exposure = 0.5 },
        gtao = true,
    },
}))
```

Profile and platform settings supply defaults. The pipeline table overrides
those defaults. Runtime overrides and property changes take precedence until
cleared. Existing profiles, `features` lists and `overrides` still work.
After the first frame, `drp.get_render_graph()` returns a copy of the active
pass order, culled passes, and resources with their producer, consumers and
first and last pass indices. The generation changes when a new plan is used.
The plan describes scheduled work. Feature diagnostics explain runtime
fallbacks such as a missing camera or unsupported depth sampling.

## Declaring passes

A feature with a builder declares all of its render hooks. Initialization,
resize, profile, message and cleanup hooks still follow the feature lifecycle.
An existing module without a builder keeps its hooks in registration order
within each [frame stage](../drp/internal/README.md).

```lua
local M = { name = "inspect" }

function M.build(graph)
    graph:hook("resolve_scene", { reads = { "scene.color", "scene.depth" } })
end

function M.resolve_scene(context, pass, frame)
    local depth = frame["scene.depth"]
    if not depth then return end
    -- Sample the depth attachment of this target in a draw to a different target.
end

return M
```

Use `graph:setting(group, key)` to read scalar settings that affect the
declarations. If only a threshold affects scheduling, pass a pure function
as the third argument. For example, with `local function nonzero(v) return v > 0 end`,
`graph:setting("motion_blur", "max_radius", nonzero)` can use the same plan
for any positive radius. The graph compares the returned
scalar when matching plans. Read uniforms from the current context in the callback.
`graph:pass({ name, stage, execute, reads, writes })` takes named fields.
Callbacks receive the context, scene pass and frame. During `begin_frame` the
second argument is also the frame. Reserve targets and submit all fullscreen
entries then, before any draw closes Defold's render list.

* Each logical resource has one writer. Give successive versions of a color
  distinct names. Pass callbacks exchange actual values on the frame or the
  shared scene pass. Never store frame handles in the builder.
* `reads` requires a producer. `optional` uses one when registered. `observes`
  only borrows a resource already needed by another consumer. A producer can
  still fail at runtime. Check the current value and provide a fallback.
* The compiler rejects duplicate writers, cycles, and reads from later stages.
  It drops unused producer passes. A hook, a pass without outputs or a pass
  with `keep = true` has side effects. An optional `ready(context)` predicate
  can skip work after preparation fails.
* `scene.linear_depth` is a separate, unjittered R32F prepass for opaque and
  masked geometry. AO requests it and clustered lighting can borrow it.
  `scene.depth` requests sampling of the actual scene depth attachment.
  A direct display target or unsupported device can leave it unavailable.
  The graph releases unused attachments after preparation. Keep temporal
  history separate from temporary targets and clear it on discontinuities.
* A PCSS light can request depth priming during the main scene draw.
  The scene renderer uses its own hardware depth attachment and the same
  jittered projection as the color draw. It shares geometry submission
  with `scene.linear_depth` but allocates no texture and adds no dependency
  on the unjittered prepass. Surface GI skips priming to preserve the
  background behind moving receivers.

## Combining camera effects

A game can configure AA, motion blur and the lens independently and switch
any of them off during play.

```lua
assert(drp.initialize({
    quality = "high",
    pipeline = {
        aa = { method = "taa", quality = "ultra", motion_vectors = true },
        hdr = true,
        exposure = true,
        motion_blur = { enabled = true, shutter_angle = 180 },
        dof = { enabled = true, focus_distance = 3, aperture = 2.8 },
        bloom = true,
    },
}))
```

| Input | Producer | Typical readers |
| --- | --- | --- |
| `shadow.plan` | Frame light snapshot | Shadow atlas rendering before the scene |
| `shadow.world` | Surface GI world-space sun and spot depth | GI lighting and receivers, optional texture budget check by the shadow atlas pass |
| `shadow.maps` | Shadow atlas rendering | Forward+ light assignment and receiver bindings |
| `scene.linear_depth` | Linear prepass | GTAO, contact shadows and compatible clustered depth reduction |
| `ao.filtered` | GTAO | Scene AO and optional contact shadow pass |
| `shadow.contacts` | Contact shadows from linear depth and admitted lights | Clustered scene visibility, including filtered AO in red |
| `scene.color`, `scene.depth` | Shared scene draw | Temporal resolve, motion blur and lens |
| `scene.motion` | Model velocity pass | Temporal resolve, motion blur and custom motion consumers |
| `scene.resolved` | Temporal resolve | Exposure, motion blur, lens and bloom |
| `scene.blurred` | Motion blur gather | Lens, bloom and presentation |
| `scene.lens` | DoF composite | Bloom and presentation |
| `display.color` | HDR presentation | SMAA |

The graph selects sampleable scene depth once when TAA, motion blur or DoF needs it.
TAA falls back to camera reprojection without model history. A jittered
projection uses raster cluster depths because the unjittered prepass can put
a surface in a different tile. The same projection is restored after GI draws.

Exposure meters sharp color. [Motion blur](../drp/features/motion_blur/README.md)
uses that color without changing temporal history. DoF composites its
two gathers before bloom.
The three temporary levels used by each gather share storage once the graph
has scheduled their last reader. On High, the radius cap and viewport
determine which levels are needed each frame. Switching `dof.quality` to
`"low"` replaces the disc gathers with two blur axes per field and two
shared quarter-resolution scratch targets. Cinematic adds a depth and blur
radius guide and one history pass per field. These passes optionally read
`scene.motion` and own persistent buffers outside the temporary target pool.
TAA and Cinematic can request the same motion pass independently.
Disabling foreground blur removes
the near passes from the graph. Active debug sources remain available
through presentation. Grading, vignette, film grain and dithering share
the final HDR draw. SMAA runs on display color. Debug views and GUI follow.

To verify a configuration, inspect `drp.get_render_graph().resources["scene.depth"].readers`
after starting a frame. Changing the focus distance keeps the same plan.
Turning off TAA drops the velocity pass if no other effect needs it. Turning
off all three depth consumers restores ordinary hardware depth.
