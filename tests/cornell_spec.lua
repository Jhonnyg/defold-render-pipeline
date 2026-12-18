-- Run from the checkout root with Lua 5.1 or LuaJIT.
package.loaded["drp.gi"] = {}
hash = function(name) return name end

local sent = {}
msg = { post = function(receiver, id, command)
	assert(receiver == "@render:" and id == "drp_debug_command")
	sent[#sent + 1] = command
end }
dofile("examples/cornell/cornell/sphere.script")

local sphere = {}
local function expect(command)
	assert(#sent == 1 and sent[1].command == command, "expected only " .. command)
	return table.remove(sent)
end

-- The renderer sends status even after set, controls and set_control.
-- None of those replies should toggle the view or trigger another request.
local function status(view)
	on_message(sphere, "drp_debug_status", { view = view })
end

local function toggle(before, after)
	on_input(sphere, "indirect", { pressed = true })
	expect("status")
	status(before)
	assert(expect("set").view == after)
	status(after)
	assert(#sent == 0)
end

local function adjust(key, view, gain)
	on_input(sphere, key, { pressed = true })
	expect("controls")
	status(view)
	assert(#sent == 0)
	on_message(sphere, "drp_debug_control", { id = "gi.a", value = 1 })
	local change = expect("set_control")
	assert(change.id == "gi.a" and change.value == gain)
	status(view)
	assert(#sent == 0)
end

adjust("dim", "none", 0.75)
toggle("none", "gi.indirect")
adjust("brighten", "gi.indirect", 1.25)
toggle("gi.indirect", "none")
print("cornell_spec: PASS")
