local graph = require("drp.internal.render_graph")
local pipeline = require("drp.internal.pipeline")

local function build(passes)
	local builder = graph.new()
	for _, pass in ipairs(passes) do
		pass.stage = pass.stage or "resolve_scene"
		pass.execute = pass.execute or function() end
		builder:pass(pass)
	end
	return builder:compile()
end

local function rejects(pattern, passes)
	local ok, err = pcall(build, passes)
	assert(not ok and tostring(err):match(pattern), tostring(err))
end

local function run()
	rejects("missing resource", { { name = "read", reads = { "missing" } } })
	rejects("multiple writers", { { name = "one", writes = { "a" } }, { name = "two", writes = { "a" } } })
	rejects("duplicate pass", { { name = "x" }, { name = "x" } })
	rejects("cycle", {
		{ name = "one", reads = { "b" }, writes = { "a" } },
		{ name = "two", reads = { "a" }, writes = { "b" } },
	})
	rejects("before its stage", {
		{ name = "early", stage = "begin_frame", reads = { "late" } },
		{ name = "late", writes = { "late" } },
	})

	local called = 0
	local plan = build({
		{ name = "present", reads = { "blurred" }, optional = { "missing" }, observes = { "unused" } },
		{ name = "debug", reads = { "color" } },
		{ name = "blur", reads = { "color" }, writes = { "blurred" } },
		{ name = "spare", writes = { "unused" }, execute = function() error("culled") end },
		{ name = "shade", writes = { "color" }, execute = function() called = called + 1 end },
	})
	plan:run("resolve_scene")
	local info = plan:describe()
	assert(called == 1 and info.culled[1] == "spare" and not plan.required.unused)
	assert(info.resources.color.first == 1 and info.resources.color.last == 3)
	assert(info.passes[4].name == "present" and info.passes[2].name == "debug")

	local hdr = require("drp.features.hdr.hdr")
	local gtao = require("drp.features.gtao.gtao")
	local function start(settings)
		return pipeline.initialize({ features = { hdr, gtao }, quality = "medium", pipeline = settings })
	end
	assert(not start({ hdr = { typo = true } }))
	assert(not start({ gtao = "on" }))
	assert(start({ hdr = { enabled = true, exposure = 2 }, gtao = false }))
	local function frame()
		pipeline.begin_frame(0.016, 640, 480)
		return assert(pipeline.get_render_graph())
	end
	info = frame()
	assert(info.generation == 1 and not info.resources["scene.linear_depth"])
	info.passes[1].name = "modified"
	assert(frame().passes[1].name ~= "modified")
	assert(pipeline.get_active_profile().settings.rendering.hdr_exposure == 2)
	assert(pipeline.set_feature_property("hdr.exposure", 1))
	assert(frame().generation == 1 and pipeline.get_active_profile().settings.rendering.hdr_exposure == 1)
	assert(pipeline.clear_runtime_overrides())
	assert(frame().generation == 1 and pipeline.get_active_profile().settings.rendering.hdr_exposure == 2)
	assert(pipeline.set_feature_property("gtao.enabled", true))
	info = frame()
	assert(info.generation == 2 and info.resources["scene.linear_depth"].writer == "depth.linear")
	pipeline.finalize()
	assert(not pipeline.get_render_graph())

	local bad = { name = "bad", build = function(g)
		g:pass({ name = "invalid", stage = "scene", reads = { "missing" }, execute = function() end })
	end }
	local ok, err = pipeline.initialize({ features = { bad } })
	assert(not ok and err:match("missing resource") and not pipeline.is_initialized())
	return true
end

return { run = run }
