local clustered = require("drp.features.clustered.config")

return {
	name = "high",
	description = "Higher quality Forward+ profile for desktop and console-class hardware.",
	extends = "medium",
	fallback = "medium",
	settings = {
		lighting = {
			cluster_tile_size = 64,
			cluster_z_slices = 24,
			max_lights_per_cluster = clustered.max_lights_per_cluster,
		},
		shadows = {
			max_updates_per_frame = 64,
			quality = "pcss",
			directional_cascades = 4,
			max_shadowed_local_lights = 12,
		},
		post = {
			gtao_quality = "high",
			temporal = true,
		},
	},
}
