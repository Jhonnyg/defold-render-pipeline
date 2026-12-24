-- Optional reverse transfer index and accepted RGB values for four bounces.
local native = require("drp.internal.native")
local M = {}

function M.threshold(value)
	local cutoff = tonumber(value)
	if not cutoff or cutoff ~= cutoff then return 0.0001 end
	-- A zero cutoff selects a different history stride. Do not send a
	-- positive Lua number that could become zero in a float uniform.
	if cutoff < 1e-30 then return 0 end
	return math.min(0.01, cutoff)
end

local function reverse_words(data)
	return math.ceil((data.link_slots or 128*data.n) / 2)
end

function M.bytes(data, exact)
	-- Link count, gather flag, ranges, dirty rows, packed reverse index,
	-- then the RGB values of groups and rows for each of four bounces.
	local history = 4 * (data.groups + data.n) * (exact and 3 or 2)
	return 4 * (2 + 2*data.groups + data.n + reverse_words(data) + history)
end

function M.allocate(data, limits, threshold)
	local bytes = M.bytes(data, threshold == 0)
	local limit = limits.max_storage_buffer_range
	if limit and limit > 0 and bytes > limit then return nil, "storage buffer limit" end
	local ok, handle, reason = pcall(native.create_storage_buffer, bytes, native.BUFFER_USAGE_DYNAMIC_DRAW)
	if not ok or not handle then return nil, tostring(ok and reason or handle) end
	data.buffers[13] = handle
	data.bytes = data.bytes + bytes
	return bytes
end

-- Count links, reserve non-overlapping ranges and scatter the row IDs.
-- Separate constants survive deferred execution of the render commands.
function M.build(data, dispatch)
	local words = reverse_words(data)
	local clear = math.max(2+2*data.groups, words)
	local counts = { math.ceil(clear/128), data.n, math.ceil(data.groups/128), data.n }
	for i, count in ipairs(counts) do
		local constants = render.constant_buffer()
		constants.gi_build = vmath.vector4(i-1, words, 0, 0)
		dispatch("invert", count, 1, constants)
	end
end

function M.gather(data, dispatch, params)
	local count = math.min(data.n, math.ceil(data.groups / 8))
	dispatch("changed", math.ceil(data.groups / 64), 1, params)
	dispatch("scatter", math.min(32768, count), math.ceil(count / 32768))
	dispatch("selective", math.min(32768, data.n), math.ceil(data.n / 32768), params)
end

return M
