-- Mips are built by the texture profile. Only the material sampler state
-- changes here, before any shadow, depth or color draw for the frame.
local config = require("drp.internal.config")
local M = { name = "textures", label = "Textures" }

local options = { "material", "bilinear", "trilinear", "2x", "4x", "8x", "16x" }
local anisotropy = { bilinear = 1, trilinear = 1, ["2x"] = 2, ["4x"] = 4, ["8x"] = 8, ["16x"] = 16 }
local state = {}

-- Stock renderers hold their materials for the lifetime of the renderer,
-- even if a model using a particular surface is spawned later.
local materials = {
	"features/aa/motion_mask",
	"features/aa/motion_transparent",
	"features/gi/atlas_mask",
	"features/gi/atlas_model",
	"features/gi/atlas_opaque",
	"features/gi/atlas_skinned",
	"features/gi/compat_skinned",
	"features/gi/depth_mask",
	"features/gi/depth_skinned",
	"features/gi/diffuse_mask",
	"features/gi/diffuse_model",
	"features/gi/diffuse_opaque",
	"features/gi/diffuse_skinned",
	"features/gi/half_probe_block_mask",
	"features/gi/half_probe_block_opaque",
	"features/gi/half_probe_bounce_mask",
	"features/gi/half_probe_bounce_opaque",
	"features/gi/half_probe_local_mask",
	"features/gi/half_probe_local_opaque",
	"features/gi/half_probe_mask",
	"features/gi/half_probe_model",
	"features/gi/half_probe_opaque",
	"features/gi/half_probe_skinned",
	"features/gi/hybrid_mask",
	"features/gi/hybrid_model",
	"features/gi/hybrid_opaque",
	"features/gi/hybrid_skinned",
	"features/gi/probe_mask",
	"features/gi/probe_model",
	"features/gi/probe_opaque",
	"features/gi/probe_skinned",
	"features/gi/rough_block_mask",
	"features/gi/rough_block_opaque",
	"features/gi/rough_bounce_mask",
	"features/gi/rough_bounce_opaque",
	"features/gi/rough_local_mask",
	"features/gi/rough_local_opaque",
	"features/gi/rough_mask",
	"features/gi/rough_model",
	"features/gi/rough_opaque",
	"features/gi/rough_skinned",
	"features/gi/volume_shadowed_model",
	"features/gi/shadowed_probe_opaque",
	"features/gi/shadowed_probe_mask",
	"features/gi/shadowed_probe_model",
	"features/gi/shadowed_probe_skinned",
	"features/gi/shadowed_diffuse_opaque",
	"features/gi/shadowed_diffuse_mask",
	"features/gi/shadowed_diffuse_model",
	"features/gi/shadowed_diffuse_skinned",
	"features/gi/shadowed_hybrid_opaque",
	"features/gi/shadowed_hybrid_mask",
	"features/gi/shadowed_hybrid_model",
	"features/gi/shadowed_hybrid_skinned",
	"features/gi/shadowed_atlas_opaque",
	"features/gi/shadowed_atlas_mask",
	"features/gi/shadowed_atlas_model",
	"features/gi/shadowed_atlas_skinned",
	"features/gi/shadowed_rough_opaque",
	"features/gi/shadowed_rough_mask",
	"features/gi/shadowed_rough_model",
	"features/gi/shadowed_rough_skinned",
	"features/gi/shadowed_half_probe_opaque",
	"features/gi/shadowed_half_probe_mask",
	"features/gi/shadowed_half_probe_model",
	"features/gi/shadowed_half_probe_skinned",
	"features/gi/volume_model",
	"features/gtao/depth_mask",
	"features/shadows/caster_mask",
	"features/shadows/caster_opaque",
	"features/shadows/caster_skinned",
	"features/shadows/receiver_mask",
	"features/shadows/receiver_opaque",
	"features/shadows/receiver_skinned",
	"features/shadows/receiver_transparent",
	"materials/cluster_depth_mask",
	"materials/cluster_depth_transparent",
	"materials/clustered_mask",
	"materials/clustered_moving",
	"materials/clustered_opaque",
	"materials/clustered_skinned",
	"materials/clustered_transparent",
	"materials/compat_mask",
	"materials/compat_opaque",
	"materials/compat_transparent",
}

function M.get_properties()
	local default = config.string("drp.texture_filtering", "material"):lower()
	if default ~= "material" and not anisotropy[default] then
		print("DRP: unknown texture filtering '" .. default .. "', using material defaults")
		default = "material"
	end
	return {
		{ id = "filtering", path = "textures.filtering", type = "enum", options = options,
		  default = default, diagnostic_key = "filtering", ui = { label = "Filtering" } },
	}
end

local function capture()
	-- The same material can also bind AO, shadow maps and skeleton data.
	-- Only these glTF samplers belong to this feature.
	local surface = {
		[hash("PbrMetallicRoughness_baseColorTexture")] = true,
		[hash("PbrMetallicRoughness_metallicRoughnessTexture")] = true,
		[hash("PbrMaterial_normalTexture")] = true,
		[hash("PbrMaterial_occlusionTexture")] = true,
		[hash("PbrMaterial_emissiveTexture")] = true,
	}
	local originals, count = {}, 0
	for _, name in ipairs(materials) do
		local path = "/drp/" .. name .. ".materialc"
		-- Smaller renderers omit whole shader families. Inspect only resident
		-- resources, without loading anything from the omitted families.
		local ok, samplers = pcall(material.get_samplers, path)
		if ok then
			local saved = {}
			for _, sampler in pairs(samplers) do
				if surface[sampler.name] then
					saved[sampler.name] = { min_filter = sampler.min_filter, max_anisotropy = sampler.max_anisotropy }
					count = count + 1
				end
			end
			if next(saved) then originals[path] = saved end
		end
	end
	return originals, count
end

local function restore()
	if state.originals then
		for path, saved in pairs(state.originals) do
			local ok, err = pcall(state.set_samplers, path, saved)
			if not ok then print("DRP: could not restore " .. path .. ": " .. tostring(err)) end
		end
	end
	state.originals, state.set_samplers, state.count, state.filtering = nil, nil, 0, "material"
end

function M.initialize()
	state = { filtering = "material", count = 0,
		profile = config.string("graphics.texture_profiles", "/builtins/graphics/default.texture_profiles") }
end

function M.begin_frame(context)
	local settings = context.profile.settings.textures
	local mode = type(settings) == "table" and settings.filtering or "material"
	if mode == state.requested and not (state.reason and context.transition) then return end
	state.requested, state.reason = mode, nil
	if mode == "material" then
		restore()
		return
	end
	if not anisotropy[mode] then
		restore()
		state.reason = "Unsupported texture filtering mode"
		return
	end
	if not (_G.material and material.get_samplers and material.set_samplers and _G.graphics
		and graphics.TEXTURE_FILTER_LINEAR and graphics.TEXTURE_FILTER_LINEAR_MIPMAP_LINEAR) then
		restore()
		state.reason = "Material sampler controls unavailable"
		return
	end
	state.set_samplers = material.set_samplers
	if not state.originals then state.originals, state.count = capture() end
	if state.count == 0 then
		state.originals = nil
		state.reason = "No DRP surface samplers available"
		return
	end

	local filter = mode == "bilinear" and graphics.TEXTURE_FILTER_LINEAR or graphics.TEXTURE_FILTER_LINEAR_MIPMAP_LINEAR
	local update = { min_filter = filter, max_anisotropy = anisotropy[mode] }
	for path, saved in pairs(state.originals) do
		local changes = {}
		for name in pairs(saved) do changes[name] = update end
		local ok, err = pcall(state.set_samplers, path, changes)
		if not ok then
			-- A partial change could leave cutouts with different depth and color coverage.
			restore()
			state.reason = "Could not set " .. path .. ": " .. tostring(err)
			return
		end
	end
	state.filtering = mode
end

function M.get_diagnostics()
	local mode = state.filtering or "material"
	local note = "Using each material's own filtering settings."
	if mode ~= "material" then
		if mode ~= "bilinear" and state.profile == "/builtins/graphics/default.texture_profiles" then
			note = "Default profile builds no mips. Select a PBR texture profile and rebuild."
		else
			note = ("%d surface samplers across all passes. %s"):format(state.count,
				anisotropy[mode] > 1 and ("Trilinear + up to " .. mode .. " anisotropy.") or "")
		end
	end
	return { available = state.reason == nil, reason = state.reason, debug_note = note,
		filtering = mode, max_anisotropy = anisotropy[mode], sampler_count = state.count, texture_profile = state.profile }
end

function M.finalize()
	restore()
	state = {}
end

return M
