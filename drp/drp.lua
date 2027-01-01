local pipeline = require("drp.internal.pipeline")
local quality = require("drp.internal.quality")
local dof_history = require("drp.features.dof.temporal")
local taa = require("drp.features.aa.taa")
local motion_blur = require("drp.features.motion_blur.motion_blur")

---@class drp.CapabilityRecord
---@field platform string Normalized platform name, such as `macos`, `windows`, or `html5`.
---@field source string Name of the provider that produced this record.
---@field adapter string|nil Active native graphics adapter, such as `vulkan`, `webgpu`, or `opengl`.
---@field native_bridge_version integer|nil Native bridge API version when the bridge is loaded.
---@field strict boolean Whether unknown required capabilities are treated as unsupported.
---@field features table<string, boolean|nil> Supported (`true`), unsupported (`false`), or unknown (`nil`) GPU features.
---@field limits table<string, number> GPU limits reported by the active capability provider.

---@class drp.Profile
---@field name string Registered profile name.
---@field description string|nil Human-readable description.
---@field fallback string|nil Profile to try when a required capability is unavailable.
---@field requirements string[] Required keys from `drp.CapabilityRecord.features`.
---@field settings table Resolved rendering settings after inheritance and platform overrides.
---@field platform_overrides table Platform-specific settings retained for inspection.

---@class drp.QualityResolution
---@field requested string Profile requested by the application.
---@field effective string Supported profile selected after capability fallback.
---@field profile drp.Profile Fully resolved effective profile.
---@field reasons string[] Reasons that higher-priority profiles were rejected.

---@class drp.State
---@field initialized boolean Whether the pipeline has been initialized.
---@field features table[] Included feature descriptors (name, label, requirements), in registration order.
---@field frame integer Number of frames begun through `drp.begin_frame()`.
---@field requested_quality string|nil Latest requested profile, including a pending request.
---@field effective_quality string|nil Currently active effective profile.
---@field pending_quality string|nil Profile waiting for the next frame boundary.
---@field active_profile drp.Profile|nil Defensive copy of the active profile.
---@field capabilities drp.CapabilityRecord|nil Defensive copy of current capabilities.
---@field viewport table|nil Current render viewport with `width` and `height`, or nil before the first frame.

---@class drp.ClusteredDiagnostics
---@field enabled boolean Whether the selected profile requests Forward+.
---@field available boolean Whether clustered GPU resources are active.
---@field grid_x integer Number of horizontal tiles.
---@field grid_y integer Number of vertical tiles.
---@field grid_z integer Number of logarithmic depth slices.
---@field cluster_count integer Total cluster count.
---@field tile_size integer Tile width and height in pixels.
---@field shader_light_capacity integer Reflected engine LightBuffer capacity.
---@field local_light_count integer Supplementary directional, point and spot lights uploaded.
---@field local_light_bytes integer Active bytes in the light record prefix.
---@field max_lights_per_cluster integer Effective per-cluster list capacity.
---@field index_capacity integer Total compact-index capacity.
---@field capacity_clamped boolean Whether device limits reduced the profile request.
---@field storage_bytes integer Total extension-owned cluster buffer bytes.
---@field maximum_light_tests integer Conservative upper bound before depth-range rejection.
---@field depth_range_culling boolean Whether tile depth ranges reject empty slices.
---@field depth_source string Cluster depth source this frame (raster, compute, off or inactive).
---@field buffer_sizes table<string, integer> Per-buffer allocation sizes.

---@class drp.ShadowDiagnostics
---@field enabled boolean Whether standalone shadows are enabled.
---@field available boolean Whether this frame used standalone shadows.
---@field reason string|nil Why shadow maps are unavailable.
---@field quality string Effective filter after overrides.
---@field pcss_points integer|nil Point lights currently receiving soft filtering.
---@field contact_count integer Lights using screen-space contacts this frame.
---@field contact_bytes integer Size of the active contact visibility target in bytes.
---@field contact_reason string|nil Why a requested contact pass was unavailable.
---@field atlas_bytes integer Estimated color and depth allocation across both atlases.
---@field registered_lights integer|nil Submitted lights requesting shadows.
---@field shadowed_lights integer|nil Lights selected for shadowing.
---@field updated_views integer|nil New depth maps rendered this frame.
---@field cached_views integer|nil Existing depth maps reused this frame.
---@field deferred_views integer|nil Views exceeding the update budget.
---@field dropped_lights integer|nil Lights rejected by atlas, light or projection limits.

---@class drp.GIDiagnostics
---@field available boolean
---@field profile string
---@field reflections string Effective reflection path for this frame.
---@field bounces integer
---@field total_bytes integer Estimated GPU payload owned by GI.
---@field budget_bytes integer Advisory target for this GI profile.
---@field budget_exceeded boolean
---@field buffer_bytes integer All GI storage buffers, including probe and volume data.
---@field probe_bytes integer Probe data and relighting scratch within buffer_bytes.
---@field volume_bytes integer L1 volume storage within buffer_bytes.
---@field shadow_bytes integer Color and depth attachments for the two shadow maps.
---@field probe_atlas_bytes integer Filtered reflection atlas.
---@field probe_pass_bytes integer Extra targets for the probe-only pass.
---@field half_ssr_bytes integer Extra targets for the hybrid pass.
---@field proxy_mask_bytes integer Active proxy lists included in the cluster buffers.

---@class drp.HDRDiagnostics
---@field enabled boolean Whether the profile requests HDR.
---@field available boolean Whether the HDR target and fullscreen draw are ready this frame.
---@field reason string|nil Why HDR is inactive.
---@field width integer Target width in physical pixels.
---@field height integer Target height in physical pixels.
---@field exposure number Manual EV, used as compensation during automatic exposure.
---@field tone_mapper string Tone-mapping curve name.
---@field color_format string Scene color format.
---@field color_bytes integer Scene color allocation, excluding depth.

---@class drp.ExposureDiagnostics
---@field enabled boolean Whether the profile requests automatic exposure.
---@field available boolean Whether this frame produced an exposure.
---@field reason string|nil Why auto exposure is inactive.
---@field history_valid boolean Whether the preceding camera sample was used.
---@field min_ev number Minimum automatic EV correction.
---@field max_ev number Maximum automatic EV correction.
---@field brighten_time number Half-life in seconds when entering shade.
---@field darken_time number Half-life in seconds when entering light.
---@field center_weight number Mix between average and center-weighted metering.
---@field passes integer Additional fullscreen draws this frame.
---@field target_bytes integer Estimated meter and history allocation in bytes.

---@class drp.MotionBlurDiagnostics
---@field enabled boolean Whether motion blur was requested.
---@field available boolean Whether the camera was sampled this frame.
---@field reason string|nil Why motion blur is inactive.
---@field history_valid boolean Whether the previous camera was usable.
---@field motion_vectors boolean Whether model motion is available in addition to camera motion.
---@field motion_reason string|nil Why only camera motion is available.
---@field shutter_angle number Shutter angle in degrees.
---@field max_radius number Half-trail limit in pixels at 1080p.
---@field passes integer Additional fullscreen draws.
---@field target_bytes integer Estimated storage excluding shared depth and model motion.

---@class drp.DoFDiagnostics
---@field enabled boolean Whether the profile requests depth of field.
---@field available boolean Whether this frame produced a depth-of-field result.
---@field reason string|nil Why depth of field is inactive.
---@field quality "low"|"high"|"cinematic" Separable blur, disc gather or temporally stabilized discs.
---@field temporal boolean Whether the Cinematic history passes ran.
---@field temporal_reason string|nil Why Cinematic fell back to the spatial gather.
---@field history_samples integer Consecutive accumulated frames, capped at eight.
---@field history_bytes integer Persistent history storage in bytes.
---@field motion_vectors boolean Whether model motion is available to Cinematic.
---@field axis_taps integer|nil Maximum color samples per axis and field when Low is active.
---@field gather_taps integer|nil Maximum color samples per field when High is active.
---@field pyramid_levels integer|nil Color levels per field when High is active.
---@field focus_distance number Focus distance in metres.
---@field aperture number Lens f-number.
---@field sensor_width number Sensor width in millimetres.
---@field focal_length number|nil Focal length derived from the projection, in millimetres.
---@field max_blur_radius number Maximum blur radius in pixels at 1080p.
---@field foreground boolean Whether surfaces in front of the focus plane can blur.
---@field background boolean Whether surfaces behind the focus plane can blur.
---@field passes integer Additional fullscreen draws this frame.
---@field target_bytes integer Estimated temporary target bytes.
---@field debug_note string|nil Lens and memory summary shown in the overlay.

---@class drp.GradingDiagnostics
---@field enabled boolean Whether the profile requests color grading.
---@field available boolean Whether grading contributed to this frame's HDR draw.
---@field reason string|nil Why grading was bypassed.
---@field strength number Overall grade contribution.
---@field lut_strength number LUT contribution within the grade.
---@field lut_size integer LUT edge length, or zero when no LUT is selected for sampling.
---@field lut_reason string|nil Why a requested LUT could not be used.
---@field passes integer Additional fullscreen draws.
---@field target_bytes integer Additional render target bytes.

---@class drp.FilmDiagnostics
---@field enabled boolean Whether any film effect is requested.
---@field available boolean Whether film settings reached this frame's HDR draw.
---@field reason string|nil Why film effects are inactive.
---@field debug_note string|nil Active effects shown in the overlay.
---@field vignette_enabled boolean Whether vignette is requested.
---@field vignette_intensity number Maximum edge darkening.
---@field vignette_radius number Radius of the clear center.
---@field vignette_softness number Fraction of the remaining radius used for the fade.
---@field vignette_roundness number Shape control from viewport proportions to a circle.
---@field center_x number Horizontal vignette center in normalized coordinates.
---@field center_y number Vertical vignette center in normalized coordinates.
---@field grain_enabled boolean Whether film grain is requested.
---@field grain_intensity number Grain amplitude control.
---@field grain_size number Grain size in pixels.
---@field grain_response number Midtone emphasis, with zero giving a uniform response.
---@field grain_animated boolean Whether grain advances at 24 frames per second.
---@field dither_enabled boolean Whether dithering is requested.
---@field dither_strength number Fraction of the full 8-bit dither amplitude.
---@field passes integer Additional fullscreen draws.
---@field target_bytes integer Additional render target bytes.

---@class drp.TextureDiagnostics
---@field available boolean Whether the selected sampler policy was applied.
---@field reason string|nil Why a requested policy could not be applied.
---@field filtering string Material defaults, bilinear, trilinear or a requested anisotropy level.
---@field max_anisotropy integer|nil Requested limit before device clamping. Nil for material defaults.
---@field sampler_count integer Overridden surface samplers across all loaded passes.
---@field texture_profile string Build profile path. Does not indicate the mip count of any individual image.

---@class drp.AADiagnostics
---@field enabled boolean Whether the profile requests anti-aliasing.
---@field available boolean Whether the effective method ran this frame.
---@field reason string|nil Why AA is inactive.
---@field fallback_reason string|nil Why TAA fell back to SMAA.
---@field method string Effective method, "off", "smaa" or "taa".
---@field quality string Selected preset, "high" or "ultra".
---@field history_samples integer|nil Temporal samples accumulated, capped at the sequence length.
---@field motion_vectors boolean Whether this frame used per-model motion vectors.
---@field motion_reason string|nil Why TAA used camera motion alone.
---@field width integer Allocated width in physical pixels.
---@field height integer Allocated height in physical pixels.
---@field target_bytes integer Estimated extra AA render-target storage in bytes.
---@field lookup_bytes integer Cached lookup data in bytes.

---@class drp.GTAODiagnostics
---@field enabled boolean Whether the profile requests screen-space AO.
---@field available boolean Whether current-frame AO passes have been queued.
---@field reason string|nil Why AO is inactive.
---@field width integer Full-resolution depth/filtered width.
---@field height integer Full-resolution depth/filtered height.
---@field raw_width integer Raw visibility width.
---@field raw_height integer Raw visibility height.
---@field quality string Effective sampling preset.
---@field resolution number Raw AO scale relative to the viewport.
---@field radius number AO search radius in scene units.
---@field intensity number Occlusion strength.
---@field power number Visibility contrast exponent.
---@field bias number Horizon-cosine bias against self-occlusion.
---@field slices integer Angular slices sampled per pixel.
---@field steps integer Samples per slice direction.
---@field temporal boolean Whether temporal accumulation is used (currently false).
---@field depth_format string Linear-depth target format.
---@field ao_format string Visibility target format.
---@field estimated_target_bytes integer Target allocation estimate, including hardware depth.

---@class drp.QualityTransition
---@field frame integer Frame on which the transition became active.
---@field dt number Delta time passed to `drp.begin_frame()`.
---@field previous drp.QualityResolution|nil Previously active resolution.
---@field current drp.QualityResolution Newly active resolution.

---@class drp.InitializeOptions
---@field pipeline table|nil Overrides by feature and property, applied above the quality profile and below runtime changes.
---@field features table[]|nil Registered feature modules, selected only in render-script initialization. An empty list includes no features.
---@field quality string|nil Initial requested profile. Defaults to `drp.default_profile`.
---@field platform string|nil Platform override, primarily useful for tests.
---@field capabilities table|nil Capability values supplied by a native provider or test.
---@field strict_capabilities boolean|nil Whether unknown required capabilities cause fallback.
---@field overrides table|nil Runtime settings merged onto the resolved profile.

---@class drp
local M = {
	---Semantic version of the public DRP Lua API.
	---@type string
	VERSION = "0.3.0",
}

---Initializes the DRP singleton.
---
---The initial quality profile is resolved immediately and becomes active during
---initialization. Repeated calls without `features` return the current state.
---Feature composition is fixed until finalize; configure it in the render script.
---@param options drp.InitializeOptions|nil Optional startup configuration.
---@return drp.State|nil state Current pipeline state, or `nil` on failure.
---@return string|nil error Error message when initialization fails.
function M.initialize(options)
	return pipeline.initialize(options)
end

---Finalizes the pipeline and clears resource declarations and listeners.
---
---Call this from a render-script callback when explicitly tearing down the
---pipeline at runtime. Defold render scripts do not have a `final()` callback;
---application exit is handled by engine/native-extension teardown.
---@return boolean finalized Always `true` after cleanup completes.
function M.finalize()
	return pipeline.finalize()
end

---Re-resolves the requested quality profile after a hot reload.
---
---When DRP is already initialized, the resolution is queued for activation at
---the next `begin_frame()`. If DRP is not initialized, this initializes it.
---@return drp.QualityResolution|drp.State|nil result Queued resolution or initialized state.
---@return string|nil error Error message when resolution or initialization fails.
function M.reload()
	return pipeline.reload()
end

---Begins a pipeline frame and commits any pending quality transition.
---
---The bundled render script calls this automatically. Applications using that
---render script should not call it themselves.
---@param dt number Delta time in seconds.
---@return drp.QualityTransition|nil transition The committed transition, or `nil` if no quality change was pending.
---@return string|nil error Error message if implicit initialization fails.
function M.begin_frame(dt)
	return pipeline.begin_frame(dt)
end

---Returns whether the DRP singleton has been initialized.
---@return boolean initialized
function M.is_initialized()
	return pipeline.is_initialized()
end

---Returns a defensive snapshot of the current pipeline state.
---
---Mutating the returned table does not change DRP's internal state.
---@return drp.State state
function M.get_state()
	return pipeline.get_state()
end

---Returns a defensive copy of the current capability record.
---@return drp.CapabilityRecord|nil capabilities `nil` before initialization.
function M.get_capabilities()
	return pipeline.get_capabilities()
end

---Replaces detected capability values and re-resolves the active request.
---
---The resulting quality resolution is queued until the next frame boundary.
---Explicit values override both the Lua baseline and native GPU provider. This
---function is primarily useful for tests and application-enforced limits.
---@param capability_overrides table Capability record fields to apply over Lua baseline detection.
---@return drp.QualityResolution|nil resolution Queued resolution, or `nil` on failure.
---@return string|nil error Error message when DRP is uninitialized or resolution fails.
function M.set_capabilities(capability_overrides)
	return pipeline.set_capabilities(capability_overrides)
end

---Returns the latest requested quality name.
---
---Unlike `get_effective_quality()`, this includes a request that is still
---waiting for the next frame boundary.
---@return string|nil name
function M.get_requested_quality()
	return pipeline.get_requested_quality()
end

---Returns the currently active quality after capability fallback.
---@return string|nil name
function M.get_effective_quality()
	return pipeline.get_effective_quality()
end

---Returns a defensive copy of the active, fully resolved profile.
---@return drp.Profile|nil profile
function M.get_active_profile()
	return pipeline.get_active_profile()
end

---Returns a snapshot of CPU-visible diagnostics for a pipeline feature.
---
---The clustered record includes grid dimensions, effective capacities, buffer
---sizes, and the conservative assignment workload. Exact occupancy and
---overflow remain GPU-resident and are visualized by the clustered heatmap.
---The GI record estimates resident GPU payload and compares it to the active
---profile's budget. Read it in the render script after drawing a frame.
---@param name string Registered feature name.
---@return drp.ClusteredDiagnostics|drp.ShadowDiagnostics|drp.HDRDiagnostics|drp.ExposureDiagnostics|drp.MotionBlurDiagnostics|drp.DoFDiagnostics|drp.GradingDiagnostics|drp.FilmDiagnostics|drp.GTAODiagnostics|drp.GIDiagnostics|drp.AADiagnostics|drp.TextureDiagnostics|nil diagnostics
---@return string|nil error
function M.get_feature_diagnostics(name)
	return pipeline.get_feature_diagnostics(name)
end

---Discard DoF history before the first frame after a cut.
function M.reset_dof_history()
	dof_history.reset()
end

---Discard temporal history on a camera cut. Call before begin_frame in the render script.
function M.reset_aa_history()
	taa.reset()
end

---Keep the next frame sharp after a camera cut. Call before begin_frame.
function M.reset_motion_blur()
	motion_blur.reset()
end

---Requests a quality profile.
---
---The profile, inheritance chain, platform overrides, requirements, and
---fallbacks are validated immediately. A successful request becomes active on
---the next `begin_frame()` call.
---@param name string Registered profile name.
---@return drp.QualityResolution|nil resolution Queued effective resolution.
---@return string|nil error Error message when the request is invalid.
function M.set_quality(name)
	return pipeline.set_quality(name)
end

---Registers or replaces a quality profile.
---
---Register project profiles before requesting them. Existing resolved-profile
---caches are invalidated automatically.
---@param name string Lowercase profile name.
---@param profile table Profile definition, including optional inheritance and fallback.
---@return boolean|nil registered `true` when the definition is accepted.
---@return string|nil error Validation error.
function M.register_profile(name, profile)
	return quality.register(name, profile)
end

---Removes a registered quality profile.
---@param name string Registered profile name.
---@return boolean removed Whether a profile existed and was removed.
function M.unregister_profile(name)
	return quality.unregister(name)
end

---Returns a defensive copy of a resolved profile definition.
---
---Inheritance is resolved, but platform overrides are not applied because no
---target platform is supplied to this inspection function.
---@param name string Registered profile name.
---@return drp.Profile|nil profile
---@return string|nil error Error message for an unknown or invalid inheritance chain.
function M.get_profile(name)
	return quality.get(name)
end

---Returns all registered quality profile names in alphabetical order.
---@return string[] names
function M.get_profile_names()
	return quality.get_names()
end

---Merges supplied fields into the current runtime settings overrides.
---
---Nested maps merge recursively; arrays and scalar values replace their fields.
---Omitted fields retain their overrides, and false is an explicit value.
---Overrides are copied and applied over the profile without mutating its
---definition. The new resolution activates next frame.
---@param overrides table Settings keyed like `profile.settings`.
---@return drp.QualityResolution|nil resolution Queued resolution.
---@return string|nil error Error message when DRP is uninitialized or the value is invalid.
function M.set_runtime_overrides(overrides)
	return pipeline.set_runtime_overrides(overrides)
end

---Clears all runtime settings overrides, or a field/subtree at a dotted path.
---
---Omitting the path or passing nil clears everything. A string such as
---"rendering.hdr_exposure" restores that field's profile value; "rendering"
---clears the whole subtree. Missing paths leave overrides unchanged. Arrays
---are cleared as whole fields. The new resolution activates next frame.
---@param path string|nil Dot-separated field names without empty segments or whitespace.
---@return drp.QualityResolution|nil resolution Queued resolution.
---@return string|nil error Error message when DRP is uninitialized, the path is invalid, or resolution fails.
function M.clear_runtime_overrides(path)
	return pipeline.clear_runtime_overrides(path)
end

---Registers a callback for committed quality transitions.
---
---Callbacks run after a pending profile becomes active at a frame boundary.
---Listener errors are logged and do not abort other listeners.
---@param callback fun(transition: drp.QualityTransition)
---@return integer|nil handle Handle used by `remove_quality_listener()`.
---@return string|nil error Error message when callback is not a function.
function M.on_quality_changed(callback)
	return pipeline.on_quality_changed(callback)
end

---Removes a quality-transition listener.
---@param handle integer Handle returned by `on_quality_changed()`.
---@return boolean removed Whether a listener existed and was removed.
function M.remove_quality_listener(handle)
	return pipeline.remove_quality_listener(handle)
end

---Returns included feature properties, current configured values, and override flags.
---Call in the render context; the debug overlay queries that context via messages.
---@return table[] properties Defensive copies, using namespaced IDs such as `gtao.radius`.
function M.get_feature_properties()
	return pipeline.get_feature_properties()
end

---Sets a feature property, validating its type and numeric domain (not slider limits).
---The update merges with other runtime overrides at the next frame boundary.
---@param id string Namespaced property ID from `get_feature_properties()`.
---@param value boolean|number|string New value.
---@return drp.QualityResolution|nil resolution
---@return string|nil error
function M.set_feature_property(id, value)
	return pipeline.set_feature_property(id, value)
end

---Select a loaded color grading LUT from a game script. The owner must keep
---the texture loaded while it is in use. Pass nil to restore the profile LUT.
---@param texture hash|string|nil Texture property or compiled .texturec path.
function M.set_color_lut(texture)
	msg.post("@render:", "drp_set_color_lut", { texture = texture })
end

---Replace the scene's additional Forward+ lights. Supply an empty array to clear.
---Submit in the render context, or from a script with script.shared_state enabled.
---All lights use linear RGB color and optional intensity. Points and spots need
---world position and range. Spots add direction and full cone angles in radians.
---Directional lights use type = "directional" and a world-space direction.
---For standalone shadows, supply a unique stable id and shadow = true or a table
---with priority, cache, bias, normal_bias, angular_diameter or source_radius.
---Set angular_diameter in degrees for the sun and source_radius in scene units
---for points and spots. Priority also selects the lights for contact shadows.
---@param lights table[]
---@return boolean|nil success
---@return string|nil error
function M.set_clustered_lights(lights)
	return require("drp.features.clustered.lights").set(lights)
end

---Invalidate all cached standalone shadow maps after changing caster geometry
---or alpha coverage. Call from the render context or a shared game script.
---@return boolean success
function M.invalidate_shadows()
	local native = require("drp.internal.native")
	if native.invalidate_shadows() then return true end
	return require("drp.features.clustered.lights").invalidate_shadows()
end

---Returns the current compiled passes, logical resources and consumers.
---The defensive snapshot is available after the first frame begins.
---@return table|nil
function M.get_render_graph()
	return pipeline.get_render_graph()
end

return M
