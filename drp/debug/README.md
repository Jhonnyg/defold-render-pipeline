# Render debug overlay

This optional collection provides the same debug controls in any scene using the
DRP renderer. Gallery and Cornell already include it.

| Key | Action |
| --- | --- |
| F1 | Show or hide the panel; the selected view stays active. |
| F2 | Select the next debug view. |
| F3 | Select the previous debug view. |
| F4 | Return to normal rendering. |

On keyboards that reserve function keys for system controls, hold Fn while
pressing the key. Camera movement and mouse controls remain available.

Use filtered AO to see the final ambient-occlusion texture without lighting or
material textures. White means unoccluded; darker pixels mean more occlusion.
Raw AO exposes the unfiltered sampling result, while scene depth helps check the
geometry used to reconstruct AO. Depth is logarithmic: nearer surfaces are dark,
farther surfaces are bright, and the empty background is black. Inspect contact
points and wall-floor corners.
Use the **View** selector at the top of the panel to choose a specific view.
Its choices come from the renderer's configured features, including custom
features. The default list includes Scene, AO, Raw AO, Scene depth, Cluster
occupancy, SMAA edges and weights, motion vectors, Exposure meter, Exposure adaptation, Focus / CoC, DoF tiles,
Near bokeh, Far bokeh, Bloom highlights and Bloom glow. Longer lists have
page buttons.
F2/F3/F4 remain available and keep the
selector synchronized. The list floats above the controls without moving or
resizing the panel. Click outside the list to dismiss it; that click does not
activate the controls underneath.

The panel reports the selected view, its availability, and texture dimensions.

## Starting in a debug view

For a project with [surface GI](../features/gi/README.md), launch with
`--config=drp.debug_view=gi.receivers` to see the receiver colors immediately.
The setting accepts a registered view ID and applies once on startup. F4
still returns to the scene. The renderer logs an unknown view ID.

Use `--config=drp_debug.start_hidden=1` to keep the panel hidden until F1.
Use `--config=drp_debug.start_feature=textures` to open a specific feature tab.
An unknown or excluded feature falls back to the first tab.
If DRP should also draw your game's ordinary `gui` materials, set
`draw_gui = 1` under `[drp]`. That pass runs before the debug panel and
stays visible when you hide the panel. Leave it off if your own renderer
already draws the game UI.

## Quality selection

For GI, use **Surface GI → GI quality** to change bounce count and reflection
quality independently of the renderer. The [GI profiles](../features/gi/README.md#choosing-a-gi-profile)
share the same bake. The footer shows the active reflection method.

The **Quality** selector switches between registered quality profiles, including
project profiles registered in the renderer's Lua context. Its choices come
from the renderer, so the GUI does not maintain its own list of tiers. The
built-in profiles appear in ascending order: `low`, `medium`, `high`, and `ultra`,
followed by project profiles in alphabetical order.

The selector shows the requested profile. **Active** shows the effective profile
after capability fallback; changes apply at the next frame boundary and refresh
the feature controls. Selecting a profile does not add excluded features or
change the selected debug view.

Runtime overrides survive profile changes, including tweaks made through the
panel. A `*` beside the profile name indicates that overrides are present. Use
the existing per-control or per-feature reset buttons to restore that profile's
values. A rejected request leaves the current settings intact and shows its
error in the panel footer. Both selectors float above the controls, and only one
can be open at a time.

## Live controls

Tabs are generated from the renderer's included features and their property
schemas. The default preset provides **AO**, **Clustered**, **HDR**, **AA**, **Textures**,
**Exposure**, **DoF**, **Bloom**, **Grading** and **Film**. A custom pipeline shows
its own set. Select a tab to edit that feature while the scene is running.
Checkboxes enable features, sliders adjust numeric settings,
and clicking a choice selects its next option. AO exposes radius, intensity,
power, bias, quality, and resolution; HDR exposes exposure; clustered lighting
exposes tile size, depth slices, and lights per cluster.

**Exposure** controls automatic metering, EV limits and the brightening and
darkening half-lives. **HDR → Exposure** adds compensation when auto exposure
is active. The **Exposure adaptation** view plots the current automatic EV in
cyan and the target in amber. The center line is zero, with one tick per stop.

**Motion blur** controls shutter angle, maximum radius and the use of model
motion. **Shutter motion** shows the strongest displacement in each tile,
including camera motion. **Motion blur result** isolates the blurred scene
before DoF and bloom. See [motion blur](../features/motion_blur/README.md).

**DoF** controls focus distance, aperture, sensor width and blur radius.
Switch **Quality** between **Low**, **High** and **Cinematic** to compare
soft blur, disc bokeh and temporal stabilization at the same focus distance.
The Cinematic footer reports the history count and motion source.
With HDR and DoF enabled, select **Focus / CoC** and move **Focus (m)**
until the subject appears black. Press **F4** to judge the result. A lower
f-number increases blur. Toggle **Foreground** and **Background** separately
to check silhouettes.

**Grading** keeps the enable switch and both strength sliders visible.
Choose **Basic** for temperature, tint, contrast and saturation or **Filter**
for RGB gains. **Low**, **Mid** and **High** control the shadow, midtone and
highlight colors. The footer shows the selected LUT dimensions or a fallback
reason. Restoring Grading settings resets the controls in every group.

**Film** has three groups with independent switches. Use **Vignette** to
adjust edge darkening and its center. In **Grain**, turn off **Animate at
24 fps** to inspect a fixed pattern. **Dither** adds a subtle, stable
pattern to reduce 8-bit banding. Check the final scene with HDR enabled.
Restoring Film settings resets all three groups.

**AA** selects Off, SMAA or TAA and the High or Ultra preset. When AA runs, the
footer shows its resolution and memory estimate. Select **SMAA edges** or
**SMAA weights** to inspect the two intermediate targets. Turn on SMAA first.
In TAA, **Model motion** toggles the use of model vectors for AA. Select **Motion vectors**
to see each pixel's direction and speed. Stationary geometry stays black.
See [AA setup](../features/aa/README.md#motion-vectors) for runtime requirements.

**Textures** cycles between material defaults, bilinear, trilinear and
2× through 16× anisotropic filtering. The footer counts the affected
samplers. [Build mipmaps](../features/textures/README.md) first to see the
difference on distant surfaces.

**Clustered lighting** switches between Forward+ and the forward fallback.
Turning it off keeps scene lights enabled; the fallback shaders evaluate up to
eight lights. It is not a master light switch. The footer explains the fallback
when clustered lighting is disabled. Choose **Cluster occupancy** in the View
selector to inspect clusters without changing the rendering-path setting.

Changes become runtime overrides on the next rendered frame. A `*` marks a
setting with an override. **R** restores one setting from the current profile;
**Restore feature settings** restores only the controls in that feature. Other
overrides stay intact. These edits are temporary and do not write profile files.
F4 resets the debug view only, leaving these controls unchanged. Return to the
scene with F4 when adjusting exposure: AO and depth debug views intentionally
display their data without HDR tone mapping or exposure.

Included features disabled by settings remain editable. Features with unsupported
capability requirements have disabled editing and a reason; reset still works.
Excluded features contribute no controls or views.

The panel reports when a feature is unavailable or when its effective setting
differs from the requested value, for example because of a device limit.
External values outside a slider's editing range remain visible; only the thumb
is clamped. Dragging that slider chooses a value within its editing range.

The panel captures a mouse press made inside it until release, including when
the pointer moves outside. Camera movement keys and mouse drags started outside
the panel continue to work. Hide the panel with F1 for an unobstructed view.

Selecting a view does not turn on the feature or change its settings. An
unavailable view leaves the scene visible and reports the reason. Without
a scene camera, only the cleared background and panel are visible. F4 changes
only the debug view: existing quality profiles and runtime overrides remain in
effect, including a previously configured `lighting.cluster_debug` heatmap.

## Add it to another project or scene

1. Add `/drp/debug/debug.collection` as a collection instance in the scene.
2. Merge the entries from `/drp/debug/debug.input_binding` into the project's
   active input binding, or map the overlay to actions you already use.
   Both resources ship inside the exported `drp/` directory and are available
   when DRP is a project dependency.

   | Input | Action |
   | --- | --- |
   | F1 | `drp_debug_toggle` |
   | F2 | `drp_debug_next` |
   | F3 | `drp_debug_previous` |
   | F4 | `drp_debug_reset` |
   | Left mouse | `drp_debug_pointer` |
   | Right mouse | `drp_debug_pointer_secondary` |
   | Middle mouse | `drp_debug_pointer_middle` |

   The left mouse button operates the controls. Right and middle bindings let
   the overlay consume presses over the panel before camera/game input sees
   them. Reuse existing actions rather than binding the same mouse button twice.

Defold uses one active input binding; adding a collection or library does not
merge bindings or inherit the library's `game.project` settings. In an existing
project, keep its input map and merge or remap the actions above. For a new project
without an existing input map, select the shipped resource directly:

```ini
[input]
game_binding = /drp/debug/debug.input_bindingc
```

To reuse an existing input map, configure action names in `game.project`:

```ini
[drp_debug]
pointer = click
pointer_secondary = right_click
pointer_middle = middle_click
```

Replace these names with actions defined in your project's input binding.
Gallery and Cornell map the primary pointer to `touch`. Gallery also maps
the secondary pointer to `VANTAGE_MOUSE_1` so the camera stays still while
you interact with the panel. The overlay works without Vantage.
Without configuration, pointer actions default to `drp_debug_pointer`,
`drp_debug_pointer_secondary`, and `drp_debug_pointer_middle`. The optional
`toggle`, `next`, `previous`, and `reset` keys override the corresponding
`drp_debug_*` action names. Panel key hints describe the default F1–F4 bindings.

The renderer works without this collection. The collection supplies input and
status UI only; debug view selection and drawing belong to the renderer. Its
GUI and font materials use the `drp_debug_overlay` tag, drawn after the selected
view so that the panel stays visible.

## Messages

The overlay communicates through messages rather than sharing Lua module state
with the render script. Send `drp_debug_command` to `@render:` with a `command`
field of `status`, `views`, `next`, `previous`, `reset`, or `set`. Use `set` with a `view`
field to select a particular view:

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set",
    view = "gtao.filtered",
})
```

| View ID | Result |
| --- | --- |
| `none` | Normal configured scene rendering. |
| `gtao.filtered` | Final, filtered AO visibility. |
| `gtao.raw` | AO visibility before filtering. |
| `gtao.depth` | Logarithmic scene depth used by AO. |
| `clustered.occupancy` | Cluster occupancy and overflow heatmap. |
| `motion_blur.tiles` | Fastest displacement per 8 × 8 tile. Stationary tiles are black. |
| `motion_blur.result` | Motion blur at zero EV before other lens effects. |
| `dof.coc` | Circle of confusion. Foreground is orange, background is blue and in-focus areas are black. |
| `dof.tiles` | Blur bounds after dilation. Black tiles skip the blur gather. |
| `dof.near` | Foreground blur weighted by coverage. |
| `dof.far` | Background blur before compositing. |

The renderer replies to the sender with `drp_debug_status`, including the selected `view`, `label`,
`available`, `reason`, and `description`. Views can also report `width` and `height`.

Status also includes `requested_quality`, `quality` (the active effective
profile), optional `pending_quality`, and `quality_overridden`.

The panel requests status, profiles, views, and controls on startup and every half-second
while visible. A `views` reply streams `drp_debug_views_begin` (`count`, `frame`),
one `drp_debug_view` per descriptor (`id`, `label`, `description`, `kind`, optional
`feature`), then `drp_debug_views_end` (`frame`). The GUI accepts only a complete
list with matching frame and unique IDs, and keeps the open list stable across
unchanged polls. Views from disabled included features remain selectable and
report why they are unavailable; excluded features contribute no choices. Each controls reply is a `drp_debug_controls_begin` message, one
`drp_debug_control` message per descriptor, then `drp_debug_controls_end`.
Descriptors carry IDs, feature names, labels, types, ranges or choices, current
values, override state, feature availability, and `editable`. The UI disables
editing when `editable == false`. The GUI does not contain
feature-specific settings paths.

Request `profiles` to receive `drp_debug_profiles_begin` (`count`, `frame`), one
`drp_debug_profile` per registered name (`id`, `label`), and
`drp_debug_profiles_end` (`frame`). This uses the same complete-list validation
and pagination as views. Register or unregister profiles in the renderer's
context; the next poll updates the dropdown.

Select a tier with the same validation, fallback, and override-preserving behavior
as `drp.set_quality()`:

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set_quality", quality = "high",
})
```

The renderer replies with status, the profile catalog, and refreshed controls
after rendering. Rejected requests also return `drp_debug_quality_error` with
`quality` and `reason`. Error text is bounded to fit a Defold message.

Control commands use the same `drp_debug_command` message:

```lua
msg.post("@render:", "drp_debug_command", {
    command = "set_control", id = "gtao.intensity", value = 1.5,
})
msg.post("@render:", "drp_debug_command", {
    command = "reset_control", id = "gtao.intensity",
})
msg.post("@render:", "drp_debug_command", {
    command = "reset_feature", feature = "gtao",
})
```

A rejected edit returns `drp_debug_control_error` with a reason. Slider movement
is coalesced to one edit per control per frame; incoming polls do not move a
thumb while it is being dragged.
