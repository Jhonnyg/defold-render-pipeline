# Clustered Lighting Feature

## Status

The clustered renderer is functionally complete for the current MVP1 scope.
Development is paused pending code review and eventual integration into the
master branch. The remaining items below are validation and hardening work;
they do not require another lighting-feature redesign.

The complete pass and resource contract is documented in
[`docs/CLUSTERED_LIGHTING.md`](../../../docs/CLUSTERED_LIGHTING.md).

Scene drawing is owned by `drp/internal/scene.lua`. This feature's
`prepare_scene` hook handles cluster depth ranges and light assignment, then
contributes constants and storage-buffer bindings to the scene pass. It does
not select the scene output target or coordinate other features. See
[scene rendering and feature stages](../../internal/README.md).

## Tile depth ranges

Select the range producer at startup with `drp.cluster_depth_mode`. For example,
use `--config=drp.cluster_depth_mode=compute` to test an existing build.

| Mode | Work before cluster assignment |
| --- | --- |
| `auto` (default) | Assign the full grid with active atlases or supplementary lights requesting shadows. Use raster ranges otherwise. |
| `raster` | Reset the buffers and accumulate opaque, masked and transparent depth ranges with fragment atomics. |
| `compute` | Read the shared linear depth for opaque and masked surfaces, then expand the ranges with the transparent draw. |
| `off` | Assign lights across all depth slices. Useful as a reference for checking lighting. |

Compute dispatches one 16 x 4 group per screen tile. It ignores the zero sky
clear, writes the tile min/max and resets the allocation counters. The graph owns
the texture. A missing target or a frame, camera or size mismatch selects raster
for that frame. Passes that explicitly skip depth ranges still use all slices.

Surface GI always uses the full grid. With shadow lights, `auto` avoids a
geometry pass and keeps the same grid when toggling supplementary shadows.
Raster ranges include conventional models and skinned receivers when they
use clustered lighting. For dense light sets, profile explicit depth modes
on your target hardware. See [shadow profiling](../../../docs/SHADOW_PROFILING.md).

The supplied clustered renderers register the compute program. Custom
renderers must also include this resource before opting in.

```text
render_resources { name: "drp_cluster_reduce_depth" path: "/drp/features/clustered/cluster_reduce_depth.compute" }
```

Check `drp.get_feature_diagnostics("clustered").depth_source` after rendering
to see which path ran. The value is `inactive` when clustering did not run.
The compute path was tested on DX12. Check coverage against `off` when using
other backends or custom materials. The linear depth pass must match the shaded
geometry, including vertex deformation, LOD and alpha cutoff.

## Implemented MVP1 functionality

- Forward+ frustum partitioning with screen tiles and logarithmic Z slices.
- View-space cluster AABB construction.
- Directional, point, and conservative spot-light assignment.
- Engine-owned `LightBuffer` UBO consumption from compute and fragment stages.
- [Additional directional, point and spot lights](../../../docs/API.md#additional-clustered-lights)
  in an SSBO, with a separate 1 to 256 entry budget per cluster.
- Optional [shadow maps](../shadows/README.md) per light. Cluster assignment
  places the index lists after the current light records and shadow metadata.
- Extension-owned cluster bounds, metadata, index, counter, overflow, and
  depth-range SSBOs.
- Persistent allocation and resizing after viewport/profile changes.
- Uniform per-cluster capacity reduction when device buffer limits require it.
- Contribution-ranked selection when a cluster exceeds its light-list limit.
- Conservative visible tile depth ranges for rejecting empty Z slices.
- Built-in glTF metallic-roughness shading for opaque and alpha-masked geometry.
- Basic transparent clustered shading with depth writes disabled and explicit
  back-to-front render-entry sorting.
- Conventional compatibility rendering without duplicate scenes.
- A compatibility-only export for devices unable to load compute/SSBO shaders.
- Perspective and orthographic cluster bounds; clip ranges crossing the eye
  use conventional shading because logarithmic slicing needs positive depth.
- Animated/per-frame light reassignment.
- Surface occupancy and overflow heatmap.
- Public CPU-visible grid, capacity, workload, and allocation diagnostics.

## Remaining before an MVP1 PR/release

### Automated coverage

- `tests/clustered_spec.lua` checks 4K dispatch dimensions, exact device-limit
  boundaries, strict capability fallback, projection invalidation, capacity
  reduction, 60 resize/profile transitions, and buffer lifetime with a mocked
  render runtime.
- `tests/cluster_geometry_spec.cpp` compiles the actual GLSL geometry helpers
  and checks perspective/orthographic rays plus 20,000 conservative spotlight
  intersection cases.
- `tests/compatibility_spec.py` checks source preservation and walks the
  exported material/render dependency graph to reject compute/SSBO resources.
- Add deterministic GPU smoke scenes for shading, masks, transparency, empty
  clusters, overflow, animated lights, and compatibility overrides. CPU tests
  do not replace backend image comparisons or GPU synchronization validation.

Required binding, workgroup, shared-memory, and uniform-buffer limits now
participate in quality resolution. See [the test commands](../../../tests/README.md).

### Runtime stress testing

- Repeatedly resize and switch between Forward+ and compatibility profiles.
- Exercise hot reload, projection changes, near/far changes, zero lights,
  maximum lights, deliberate overflow, finalization, and reinitialization.
- Verify that storage use stabilizes and deleted handles are never rebound.

### Backend validation

- Manually verify the intended Metal, Vulkan, DirectX, and WebGPU targets.
- Capture normal shading and heatmap output for comparison.
- Verify masks, transparency, animated lights, resize, and profile switching on
  every supported backend.

### Performance baseline

- Capture reset, depth-range, bounds, assignment, opaque, mask, and transparent
  GPU timings independently.
- Compare representative resolutions, profiles, and light counts.
- Confirm that the depth-range pass is a net benefit for representative scenes.

### Packaging contract

- Record the minimum Defold revision containing the required SSBO and
  `LightBuffer` support.
- Finalize required `game.project` settings and dependency versions.
- Review the public Lua diagnostics/API and the native bridge before merging.

## Deferred and non-blocking

- Native glTF opaque/mask/transparent material selection. This is proposed as
  an engine feature in
  [`docs/GLTF_PBR_SURFACE_MODES.md`](../../../docs/GLTF_PBR_SURFACE_MODES.md).
- Public engine capability/limit APIs and removal of DRP's temporary private
  declarations.
- Cleanup of misleading engine SSBO reflection warnings.
- Hierarchical scene depth or a reusable depth pyramid.
- Order-independent transparency.
- Asynchronous GPU counter readback.
- A dedicated full-screen cluster/Z-slice inspector.
- Shadows, ambient occlusion, and further post-processing; these are separate DRP
  features rather than clustered-lighting MVP1 requirements.

## Debug panel

The **Clustered lighting** checkbox selects Forward+ or the forward fallback;
it leaves the scene's light components enabled. The fallback evaluates up to
eight lights. Use the panel's **View → Cluster occupancy** selection to inspect
cluster occupancy and overflow independently of this checkbox.
