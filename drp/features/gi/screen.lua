-- One current-frame source for screen-space reflections. RGB is outgoing
-- diffuse light plus emission. Alpha holds positive linear view depth.
local M = {}
local target, hits, filtered, width, height

function M.release()
	if target then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(target)
		render.delete_render_target(hits)
		render.delete_render_target(filtered)
	end
	target, hits, filtered, width, height, M.reason = nil, nil, nil, nil, nil, nil
end

local function create(name, filter)
	return render.render_target(name, {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = graphics.TEXTURE_FORMAT_RGBA16F, width = width, height = height,
			min_filter = filter, mag_filter = filter,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			flags = render.TEXTURE_BIT,
		},
		[graphics.BUFFER_TYPE_DEPTH_BIT] = {
			format = graphics.TEXTURE_FORMAT_DEPTH, width = width, height = height,
		},
	})
end

function M.prepare(context, pass)
	local viewport = context.viewport
	if not viewport or viewport.width < 1 or viewport.height < 1 then return false end
	if pass.constants.cluster_debug.x > 0 then return false end
	if width == viewport.width and height == viewport.height then return target ~= nil end
	M.release()
	width, height = viewport.width, viewport.height
	local ok, rt = pcall(create, "drp_gi_source", graphics.TEXTURE_FILTER_NEAREST)
	if ok and rt then
		target = rt
		ok, rt = pcall(create, "drp_gi_hits", graphics.TEXTURE_FILTER_LINEAR)
	end
	if ok and rt then
		hits = rt
		ok, rt = pcall(create, "drp_gi_filtered", graphics.TEXTURE_FILTER_LINEAR)
	end
	if not ok or not rt then
		if hits then render.delete_render_target(hits) end
		hits = nil
		if target then render.delete_render_target(target) end
		target = nil
		M.reason = " unavailable · using links"
		print("DRP reflection source unavailable: " .. tostring(rt))
		return false
	end
	filtered = rt
	return true
end

-- render.draw retains the constant buffer. Give the first draw its own
-- settings so it cannot sample the target it is currently writing.
local SOURCE_CONSTANTS = {
	"cluster_grid", "cluster_screen", "cluster_z_params", "cluster_debug",
	"gi_lookup", "gi_motion", "gi_vertex_gains", "gi_settings",
}

local function stage(context, pass, output, mode)
	local constants = render.constant_buffer()
	for _, name in ipairs(SOURCE_CONSTANTS) do
		constants[name] = pass.constants[name]
	end
	if pass.gi_volume_models then
		constants.gi_volume_options = pass.constants.gi_volume_options
		constants.volume_sky = pass.constants.volume_sky
	end
	constants.cluster_projection = context.camera.projection
	constants.drp_ao_projection = context.camera.projection
	constants.drp_ao_settings = vmath.vector4(0)
	constants.gi_vertex_gloss = vmath.vector4(0)
	constants.gi_gloss = vmath.vector4(0, 0, 0, pass.constants.gi_gloss.w)
	constants.gi_screen = vmath.vector4(mode, 1 / width, 1 / height, context.camera.near)
	local source = {
		target = output, linear_output = true, constants = constants,
		surface_gi = true, gi_volume_models = pass.gi_volume_models, gi_adaptive = pass.gi_adaptive, lighting_path = pass.lighting_path,
		textures = {}, storage_buffers = pass.storage_buffers,
		clear = {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(0),
			[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
		},
	}
	for i, texture in ipairs(pass.textures) do source.textures[i] = texture end
	return source
end

function M.attach(context, pass, hybrid)
	local capture = stage(context, pass, target, -1)
	local trace = stage(context, pass, hits, -2)
	local input = { sampler = "gi_source", target = target, attachment = graphics.BUFFER_TYPE_COLOR0_BIT }
	trace.textures[#trace.textures + 1] = input
	local filter = stage(context, pass, filtered, -3)
	filter.textures[#filter.textures + 1] = input
	filter.textures[#filter.textures + 1] = {
		sampler = "gi_hits", target = hits, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
	}
	pass.reflection_passes = { capture, trace, filter }
	pass.textures[#pass.textures + 1] = input
	pass.constants.drp_ao_projection = context.camera.projection
	pass.constants.gi_screen = vmath.vector4(hybrid and 2 or 1, 1 / width, 1 / height, context.camera.near)
	pass.textures[#pass.textures + 1] = {
		sampler = "gi_hits", target = filtered, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
	}
end

return M
