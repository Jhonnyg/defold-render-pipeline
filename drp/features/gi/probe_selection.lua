-- Local box influence depends only on XZ. Cache up to two normalized
-- weights per cell. Complex overlaps and sharp fades use the exact shader.
local M = {}
local SIDE = 128
local EMPTY = string.rep("\0", 8)

local function number(bits)
	local exponent = math.floor(bits / 8388608) % 256
	if exponent == 255 then return nil end
	local fraction = (bits % 8388608) / 8388608
	local magnitude = exponent == 0 and fraction * 2^-126 or (1 + fraction) * 2^(exponent - 127)
	return bits < 2147483648 and magnitude or -magnitude
end

local function axis(bytes, read, start, lower, upper, fade)
	local a, b = start + lower*4, start + upper*4
	local lo, hi, width = number(read(bytes,a)), number(read(bytes,b)), number(read(bytes,start + fade*4))
	if not lo or not hi or not width or width <= 0 or hi <= lo then return end
	return { lo = lo, hi = hi, width = width, lower = a, upper = b }
end

local function prepare(probes, key, bytes)
	local left, right = probes[1][key], probes[1][key]
	for _, probe in ipairs(probes) do
		local axis = probe[key]
		if axis.lo < left.lo then left = axis end
		if axis.hi > right.hi then right = axis end
	end
	local step = (right.hi-left.lo)/SIDE
	for _, probe in ipairs(probes) do
		local axis = probe[key]
		axis.first = math.floor((axis.lo-left.lo)/step)
		axis.last = math.ceil((axis.hi-left.lo)/step)-1
		axis.sharp = axis.width < 2*step
		for i = 0, SIDE do
			local p = left.lo + step*i
			local t = math.min(1, math.max(0, math.min(p-axis.lo, axis.hi-p)/axis.width))
			axis[i] = t*t*(3-2*t)
		end
	end
	return bytes:sub(left.lower,left.lower+3), bytes:sub(right.upper,right.upper+3)
end

local function weight(a,b,x,z)
	local first = a.x[x]*a.z[z]
	local second = b and b.x[x]*b.z[z] or 0
	if first + second < 1e-6 then return end
	return math.floor(255*second/(first+second)+0.5)
end

local function cell(probes,x,z)
	local a,b
	for _, p in ipairs(probes) do
		if x >= p.x.first and x <= p.x.last and z >= p.z.first and z <= p.z.last then
			if b or p.x.sharp or p.z.sharp then return EMPTY end
			if a then b = p else a = p end
		end
	end
	if not a then return EMPTY end
	local w00,w10 = weight(a,b,x,z), weight(a,b,x+1,z)
	local w01,w11 = weight(a,b,x,z+1), weight(a,b,x+1,z+1)
	if not (w00 and w10 and w01 and w11) then return EMPTY end
	return string.char(a.id,b and b.id or 0,0,0,w00,w10,w01,w11)
end

-- Input is a validated RPL4 payload, including the unwrapped form of RPL5.
function M.build(bytes, count, stride, read)
	local probes = {}
	for id = 1, count do
		local start = 1 + 4*(388 + (id-1)*stride)
		if read(bytes,start+12) % 4 >= 2 then
			local x = axis(bytes,read,start,7,11,14)
			local z = axis(bytes,read,start,12,13,15)
			if not x or not z then return end
			probes[#probes+1] = { id = id, x = x, z = z }
		end
	end
	if #probes == 0 then return end
	local x0,x1 = prepare(probes,"x",bytes)
	local z0,z1 = prepare(probes,"z",bytes)
	local cells = { x0,z0,x1,z1 }
	local used = 0
	for z = 0, SIDE-1 do
		for x = 0, SIDE-1 do
			local entry = cell(probes,x,z)
			if entry ~= EMPTY then used = used + 1 end
			cells[#cells+1] = entry
		end
	end
	if used > 0 then return table.concat(cells), used end
end

return M
