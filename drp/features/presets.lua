-- Explicit requires keep every preset's Lua dependencies visible to Bob.
local gtao = require("drp.features.gtao.gtao")
local shadows = require("drp.features.shadows.shadows")
local clustered = require("drp.features.clustered.clustered")
local hdr = require("drp.features.hdr.hdr")
local exposure = require("drp.features.exposure.exposure")
local motion_blur = require("drp.features.motion_blur.motion_blur")
local dof = require("drp.features.dof.dof")
local bloom = require("drp.features.bloom.bloom")
local grading = require("drp.features.grading.grading")
local film = require("drp.features.film.film")
local aa = require("drp.features.aa.aa")
local textures = require("drp.features.textures.textures")
local config = require("drp.internal.config")

local M = {}

function M.default()
	local features = { gtao, clustered, hdr, shadows }
	if config.string("drp.gi_path", "") ~= "" then
		features[#features + 1] = require("drp.features.gi.gi")
	end
	features[#features + 1] = exposure
	features[#features + 1] = motion_blur
	features[#features + 1] = dof
	features[#features + 1] = bloom
	features[#features + 1] = grading
	features[#features + 1] = film
	features[#features + 1] = aa
	features[#features + 1] = textures
	return features
end

function M.compatibility()
	return { gtao, hdr, exposure, motion_blur, dof, bloom, grading, film, aa, textures }
end

return M
