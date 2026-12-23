-- Explicit requires keep every preset's Lua dependencies visible to Bob.
local gtao = require("drp.features.gtao.gtao")
local clustered = require("drp.features.clustered.clustered")
local hdr = require("drp.features.hdr.hdr")
local aa = require("drp.features.aa.aa")
local config = require("drp.internal.config")

local M = {}

function M.default()
	local features = { gtao, clustered, hdr }
	if config.string("drp.gi_path", "") ~= "" then
		features[#features + 1] = require("drp.features.gi.gi")
	end
	features[#features + 1] = aa
	return features
end

function M.compatibility()
	return { gtao, hdr, aa }
end

return M
