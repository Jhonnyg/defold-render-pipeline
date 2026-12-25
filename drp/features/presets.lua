-- Explicit requires keep every preset's Lua dependencies visible to Bob.
local gtao = require("drp.features.gtao.gtao")
local clustered = require("drp.features.clustered.clustered")
local hdr = require("drp.features.hdr.hdr")
local exposure = require("drp.features.exposure.exposure")
local bloom = require("drp.features.bloom.bloom")
local config = require("drp.internal.config")

local M = {}

function M.default()
	local features = { gtao, clustered, hdr }
	if config.string("drp.gi_path", "") ~= "" then
		features[#features + 1] = require("drp.features.gi.gi")
	end
	features[#features + 1] = exposure
	features[#features + 1] = bloom
	return features
end

function M.compatibility()
	return { gtao, hdr, exposure, bloom }
end

return M
