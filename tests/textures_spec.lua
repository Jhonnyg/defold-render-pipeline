local M = {}

function M.run()
	local pipeline = require("drp.internal.pipeline")
	local old = { sys = _G.sys, graphics = _G.graphics, material = _G.material, hash = _G.hash }
	local project = {}
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	_G.hash = function(name) return name end
	_G.graphics = { TEXTURE_FILTER_LINEAR = 2, TEXTURE_FILTER_LINEAR_MIPMAP_LINEAR = 6 }

	local base = "PbrMetallicRoughness_baseColorTexture"
	local normal = "PbrMaterial_normalTexture"
	local function sampler(name, filter, af)
		return { name = name, min_filter = filter, max_anisotropy = af, mag_filter = 2, u_wrap = 3 }
	end
	local color = sampler(base, 2, 1)
	local depth = sampler(base, 2, 1)
	local gi = sampler(normal, 6, 2)
	local pose = sampler("pose_matrix_cache", 1, 1)
	local ao = sampler("drp_ao_texture", 1, 1)
	local shadow = sampler("gi_shadow", 1, 1)
	local loaded = {
		["/drp/materials/clustered_mask.materialc"] = { color, ao },
		["/drp/features/gtao/depth_mask.materialc"] = { depth },
		["/drp/features/gi/receiver_skinned.materialc"] = { gi, pose, shadow },
	}
	local reads, writes, fail_at = 0, 0
	local api = {
		get_samplers = function(path)
			reads = reads + 1
			return assert(loaded[path], "absent from this renderer")
		end,
		set_samplers = function(path, updates)
			writes = writes + 1
			for _, info in ipairs(loaded[path]) do
				local flags = updates[info.name]
				if flags then
					assert(info.name == base or info.name == normal)
					assert(not flags.mag_filter and not flags.u_wrap)
					info.min_filter, info.max_anisotropy = flags.min_filter, flags.max_anisotropy
				end
			end
			if writes == fail_at then error("sampler write failed") end
		end,
	}
	_G.material = api
	local function frame()
		local _, err = pipeline.begin_frame(0, 800, 600)
		assert(not err, err)
		return assert(pipeline.get_feature_diagnostics("textures"))
	end
	local function choose(mode)
		assert(pipeline.set_feature_property("textures.filtering", mode))
		return frame()
	end
	local function original()
		assert(color.min_filter == 2 and depth.min_filter == 2 and color.max_anisotropy == 1)
		assert(gi.min_filter == 6 and gi.max_anisotropy == 2)
		assert(ao.min_filter == 1 and shadow.min_filter == 1 and pose.min_filter == 1)
	end

	assert(pipeline.initialize({ quality = "low" }))
	assert(frame().filtering == "material" and reads == 0 and writes == 0)
	assert(not pipeline.set_feature_property("textures.filtering", "3x"))
	assert(pipeline.set_feature_property("textures.filtering", "4x"))
	original() -- Settings take effect at the next frame boundary.
	local info = frame()
	assert(info.available and info.sampler_count == 3 and info.debug_note:match("no mips"))
	local before_reads, before_writes = reads, writes
	frame()
	assert(pipeline.set_feature_property("aa.method", "smaa"))
	frame()
	assert(reads == before_reads and writes == before_writes)
	for _, mode in ipairs({ "bilinear", "trilinear", "2x", "4x", "8x", "16x" }) do
		local level = tonumber(mode:match("^(%d+)x$")) or 1
		info = choose(mode)
		assert(info.filtering == mode and info.max_anisotropy == level)
		for _, s in ipairs({ color, depth, gi }) do
			assert(s.min_filter == (mode == "bilinear" and 2 or 6))
			assert(s.max_anisotropy == level and s.u_wrap == 3 and s.mag_filter == 2)
		end
	end
	assert(reads == before_reads, "do not replace originals when switching presets")
	assert(choose("material").sampler_count == 0)
	original()
	fail_at = writes + 2
	info = choose("8x")
	assert(not info.available and info.filtering == "material" and info.reason:match("write failed"))
	original()
	before_writes = writes
	assert(not frame().available and writes == before_writes)
	assert(choose("8x").available)
	pipeline.finalize()
	original()

	project["drp.clustered_resources"] = "0"
	project["drp.texture_filtering"] = "4X"
	project["graphics.texture_profiles"] = "/drp/features/textures/pbr.texture_profiles"
	loaded = { ["/drp/materials/compat_mask.materialc"] = { color, ao } }
	_G.material = nil
	assert(pipeline.initialize({ quality = "low" }))
	assert(frame().reason:match("unavailable"))
	_G.material = api
	assert(choose("trilinear").sampler_count == 1)
	assert(pipeline.clear_runtime_overrides("textures"))
	info = frame()
	assert(info.filtering == "4x" and color.max_anisotropy == 4 and not info.debug_note:match("no mips"))
	pipeline.finalize()
	original()
	_G.sys, _G.graphics, _G.material, _G.hash = old.sys, old.graphics, old.material, old.hash
	return true
end

return M
