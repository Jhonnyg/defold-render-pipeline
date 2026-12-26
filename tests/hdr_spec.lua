local M = {}

-- Verifies HDR activation and fallback without scene geometry, including native submission failures.
function M.run()
	local saved = {}
	for _, name in ipairs({ "render", "graphics", "vmath", "camera", "sys", "hash", "drp_native" }) do
		saved[name] = rawget(_G, name)
	end
	_G.hash = function(value) return value end
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function() return {} end,
	}
	local events, targets = {}, {}
	local next_id, allocations, deletions, attempts = 0, 0, 0, 0
	local fail_allocation, fail_depth = false, false
	local fail_submission, submitted = false, false
	local submissions = 0
	local active_target, bound_texture
	local function event(name, ...)
		events[#events + 1] = { name, ... }
	end
	local function submit_fullscreen(material)
		assert(material == "/drp/features/hdr/tonemap.materialc")
		assert(next(targets), "submit only after target allocation succeeds")
		submissions = submissions + 1
		event("submit")
		if fail_submission then return nil, "render list full" end
		submitted = true
		return true
	end
	_G.drp_native = nil
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "backbuffer",
		TEXTURE_BIT = 1,
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function(_, attachments)
			attempts = attempts + 1
			if fail_allocation then error("allocation failure") end
			if fail_depth and attachments.BUFFER_TYPE_DEPTH_BIT.flags then error("depth texture unavailable") end
			next_id = next_id + 1
			targets[next_id] = attachments
			allocations = allocations + 1
			assert(attachments.BUFFER_TYPE_COLOR0_BIT.format == "TEXTURE_FORMAT_RGBA16F")
			assert(attachments.BUFFER_TYPE_DEPTH_BIT)
			return next_id
		end,
		set_render_target = function(target)
			assert(target == "backbuffer" or targets[target], "deleted target rebound")
			active_target = target
			event("target", target)
		end,
		delete_render_target = function(target)
			assert(targets[target] and active_target ~= target, "deleting bound/dead target")
			targets[target] = nil
			deletions = deletions + 1
		end,
		enable_texture = function(_, target)
			assert(targets[target] and target ~= active_target, "render-target feedback")
			bound_texture = target
			event("texture", target)
		end,
		disable_texture = function() bound_texture = nil; event("unbind") end,
		draw = function(predicate, options)
			assert(predicate == "drp_hdr_tonemap")
			assert(submitted, "resolve requires a fullscreen entry submitted this frame")
			assert(active_target == "backbuffer" and targets[bound_texture])
			event("resolve", options.constants.hdr_settings.x)
		end,
	}, { __index = function(_, name) return function(...) event(name, ...) end end })
	local hdr = require("drp.features.hdr.hdr")
	local targets_pool = require("drp.internal.scene_targets")
	local resources = require("drp.internal.resources")
	resources.reset()
	hdr.initialize()
	local context = {
		profile = { settings = { rendering = { hdr = true, hdr_exposure = 0 }, lighting = {} } },
		capabilities = { strict = true, features = { float_render_targets = true }, limits = {} },
		viewport = { width = 960, height = 640 },
	}
	local outputs
	local function begin()
		events = {}
		submitted = false
		targets_pool.begin_frame()
		outputs = { required = { ["scene.depth"] = (context.profile.settings.post or {}).dof } }
		hdr.begin_frame(context, outputs)
		targets_pool.trim()
		return hdr.get_diagnostics()
	end
	local function scene_pass(rendered)
        local pass = { target = render.RENDER_TARGET_DEFAULT, linear_output = false, rendered = rendered }
        hdr.configure_scene(context, pass)
        return pass
    end
    local function frame()
		local info = begin()
		local pass = scene_pass(true)
        render.set_render_target(pass.target)
        hdr.render_after_scene(context, pass)
		assert(not bound_texture, "resolve must unbind its scene texture")
		return info
	end
	assert(not frame().available and allocations == 0, "missing bridge must retain LDR without allocation")
	_G.drp_native = {}
	assert(not frame().available and allocations == 0, "old bridge must retain LDR without allocation")
	local native = require("drp.internal.native")
	local ok, err = native.submit_fullscreen("/drp/features/hdr/tonemap.materialc")
	assert(not ok and err, "old bridges must return a graceful unsupported result")
	_G.drp_native.submit_fullscreen = submit_fullscreen
	local info = frame()
	assert(info.available and allocations == 1 and submissions == 1, "renderer must activate HDR without a scene object")
	assert(outputs.sampleable_depth == false and not targets[outputs.linear_target].BUFFER_TYPE_DEPTH_BIT.flags)
	assert(info.color_bytes == 960 * 640 * 8)
	assert(scene_pass(false).linear_output == true)
	frame()
	assert(allocations == 1 and submissions == 2, "stable frames must reuse the target and resubmit geometry")
	-- A transient submission failure falls back before scene drawing and recovers without target churn.
	fail_submission = true
	info = frame()
	assert(not info.available and info.reason:match("render list full"))
	assert(not outputs.linear_target and not outputs.sampleable_depth)
	assert(scene_pass(false).target == "backbuffer" and scene_pass(false).linear_output == false)
	assert(allocations == 1 and deletions == 0, "retain the target for submission retry")
	for _, call in ipairs(events) do assert(call[1] ~= "resolve", "failed submission must not resolve") end
	fail_submission = false
	info = frame()
	assert(info.available and not info.reason and allocations == 1 and submissions == 4)
	context.profile.settings.rendering.hdr_exposure = 2
	frame()
	local resolve
	for _, call in ipairs(events) do if call[1] == "resolve" then resolve = call end end
	assert(resolve and resolve[2] == 2 and allocations == 1)
	-- No active camera / scene submission: do not display stale target contents.
	begin()
    hdr.render_after_scene(context, scene_pass(false))
    hdr.render_after_scene(context, { target = "foreign-target", rendered = true, linear_output = true })
	assert(#events == 1 and events[1][1] == "submit")
	-- Shared scene views bypass tone mapping without changing the HDR setting.
	context.debug = { view = "clustered.occupancy", bypass_post = true }
	info = frame()
	assert(not info.available and info.enabled and info.reason == "scene debug view bypass")
	assert(next(targets) == nil and scene_pass(false).linear_output == false)
	context.debug = nil
	assert(frame().available)
	-- An enabled debug view must remain display-referred and skip the resolve.
	context.profile.settings.lighting.cluster_debug = true
	assert(not frame().available and next(targets) == nil and scene_pass(false).linear_output == false)
	context.debug = { view = "gtao.filtered", bypass_post = false }
	assert(frame().available and context.profile.settings.lighting.cluster_debug)
	context.debug.view = "none"
	assert(not frame().available, "returning to scene restores legacy heatmap bypass")
	context.debug = nil
	context.profile.settings.lighting.cluster_debug = false
	assert(frame().available)
	-- Requesting depth must preserve HDR even if the device cannot supply it.
	local ordinary = outputs.linear_target
	context.profile.settings.post = { dof = true }
	assert(frame().available and not outputs.sampleable_depth and outputs.linear_target == ordinary,
		"strict mode rejects unknown depth support")
	context.capabilities.features.sampleable_depth = false
	context.capabilities.strict = false
	assert(frame().available and not outputs.sampleable_depth and outputs.linear_target == ordinary)
	context.capabilities.features.sampleable_depth = nil
	assert(frame().available and outputs.sampleable_depth, "non-strict mode can try a depth texture")
	local sampled = outputs.linear_target
	local depth = targets[sampled].BUFFER_TYPE_DEPTH_BIT
	assert(depth.flags == render.TEXTURE_BIT and depth.format == graphics.TEXTURE_FORMAT_DEPTH)
	assert(depth.min_filter == graphics.TEXTURE_FILTER_NEAREST and depth.mag_filter == graphics.TEXTURE_FILTER_NEAREST)
	assert(depth.u_wrap == graphics.TEXTURE_WRAP_CLAMP_TO_EDGE and depth.v_wrap == graphics.TEXTURE_WRAP_CLAMP_TO_EDGE)
	context.capabilities.features.sampleable_depth = true
	context.capabilities.strict = true
	assert(frame().available and outputs.sampleable_depth and outputs.linear_target == sampled)
	context.profile.settings.post.dof = false
	assert(frame().available and not outputs.sampleable_depth and not targets[sampled])
	assert(not targets[outputs.linear_target].BUFFER_TYPE_DEPTH_BIT.flags)
	context.profile.settings.post.dof = true
	fail_depth = true
	local before = attempts
	assert(frame().available and outputs.sampleable_depth == false and attempts == before + 2)
	ordinary = outputs.linear_target
	assert(not targets[ordinary].BUFFER_TYPE_DEPTH_BIT.flags)
	assert(frame().available and outputs.linear_target == ordinary and attempts == before + 2,
		"failed depth allocation must not cause attachment churn")
	context.profile.settings.post.dof = false
	assert(frame().available and outputs.linear_target == ordinary)
	fail_depth = false
	context.profile.settings.post.dof = true
	assert(frame().available and outputs.sampleable_depth, "reenabling DoF retries depth allocation")
	context.profile.settings.post.dof = false
	-- Resize and HDR/profile toggles have balanced resource ownership.
	for index = 1, 40 do
		context.viewport.width = 640 + index
		context.viewport.height = 480 + index
		context.profile.settings.rendering.hdr = index % 3 ~= 0
		local previous_submissions = submissions
		info = frame()
		assert(info.available == context.profile.settings.rendering.hdr)
		assert(submissions - previous_submissions == (info.available and 1 or 0), "disabled HDR must not submit geometry")
		assert(allocations - deletions == (info.available and 1 or 0))
	end
	context.profile.settings.rendering.hdr = true
	context.capabilities.features.float_render_targets = false
	assert(not frame().available and next(targets) == nil)
	context.capabilities.features.float_render_targets = nil
	assert(not frame().available, "strict mode rejects unknown support")
	context.capabilities.strict = false
	assert(frame().available, "non-strict mode can attempt an unknown target")
	context.capabilities.limits.max_texture_size_2d = 128
	assert(not frame().available and next(targets) == nil)
	context.capabilities.limits.max_texture_size_2d = nil
	fail_allocation = true
	assert(not frame().available and scene_pass(false).linear_output == false)
	local failed_attempts = attempts
	frame()
	assert(attempts == failed_attempts, "allocation failure must not retry every frame")
	fail_allocation = false
	context.transition = {}
	assert(frame().available, "profile reload can retry allocation")
	context.transition = nil
	for _, value in ipairs({ math.huge, -math.huge, 0 / 0, "bad" }) do
		context.profile.settings.rendering.hdr_exposure = value
		assert(frame().exposure == 0)
	end
	context.profile.settings.rendering.hdr_exposure = 100
	assert(frame().exposure == 16)
	_G.drp_native = nil
	assert(not frame().available and next(targets) == nil, "bridge loss must release the HDR target")
	hdr.finalize()
	targets_pool.finalize()
	assert(allocations == deletions)
	resources.reset()
	for _, name in ipairs({ "render", "graphics", "vmath", "camera", "sys", "hash", "drp_native" }) do
		_G[name] = saved[name]
	end
	return true
end

return M
