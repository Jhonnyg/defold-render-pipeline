local drp = require("drp.drp")
local pipeline = require("drp.internal.pipeline")

-- Keep the presentation feature last and register bloom before the lens.
-- The resulting schedule must match the one used by the stock renderer.
local function run()
	assert(drp.initialize({
		features = {
			require("drp.features.bloom.bloom"),
			require("drp.features.dof.dof"),
			require("drp.features.grading.grading"),
			require("drp.features.film.film"),
			require("drp.features.exposure.exposure"),
			require("drp.features.aa.aa"),
			require("drp.features.hdr.hdr"),
		},
		pipeline = {
			hdr = true, aa = { method = "taa", motion_vectors = true },
			exposure = true, dof = { enabled = true, focus_distance = 3 },
			bloom = true, film = { grain_enabled = true }, grading = true,
		},
	}))

	local function frame()
		local _, err = pipeline.begin_frame(1 / 60, 960, 540)
		assert(not err, err)
		local graph = assert(drp.get_render_graph())
		local order = {}
		for index, node in ipairs(graph.passes) do
			assert(not order[node.name])
			order[node.name] = index
		end
		return graph, order
	end
	local plan, order = frame()
	assert(order["hdr.begin_frame"] < order["dof.begin_frame"])
	assert(order["hdr.configure_scene"] < order["aa.configure_scene"])
	local previous = 0
	for _, name in ipairs({ "scene.draw", "motion.draw", "aa.resolve_scene", "exposure.resolve_scene",
		"dof.coc", "dof.near", "dof.far", "dof.composite", "bloom.resolve_scene",
		"hdr.render_after_scene", "aa.render_after_scene" }) do
		assert(order[name] > previous, name)
		previous = order[name]
	end
	local readers = {}
	for _, name in ipairs(plan.resources["scene.depth"].readers) do readers[name] = true end
	assert(readers["aa.resolve_scene"] and readers["dof.coc"])
	assert(order["exposure.resolve_scene"] < order["grading.resolve_scene"])
	assert(order["grading.resolve_scene"] < order["hdr.render_after_scene"])
	assert(order["film.resolve_scene"] < order["hdr.render_after_scene"])
	assert(drp.set_feature_property("dof.focus_distance", 4))
	assert(frame().generation == plan.generation)
	assert(drp.set_feature_property("aa.method", "smaa"))
	plan, order = frame()
	assert(not order["motion.draw"] and not order["aa.resolve_scene"] and order["dof.coc"])
	assert(#plan.resources["scene.depth"].readers > 0)
	assert(drp.set_feature_property("dof.enabled", false))
	plan, order = frame()
	assert(not order["dof.coc"] and #plan.resources["scene.depth"].readers == 0)
	assert(drp.set_feature_property("aa.method", "taa"))
	plan, order = frame()
	assert(order["motion.draw"] and not order["dof.coc"])
	assert(#plan.resources["scene.depth"].readers == 1)
	assert(plan.resources["scene.depth"].readers[1] == "aa.resolve_scene")
	drp.finalize()
	return true
end

return { run = run }
