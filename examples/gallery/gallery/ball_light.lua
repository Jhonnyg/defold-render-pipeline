-- The material controls the visible glow. The proxy supplies the HDR
-- radiance that illuminates the room, even in complete shadow.
return {
	albedo = vmath.vector3(0.76, 0.008, 0.003),
	emission = vmath.vector3(6, 0.024, 0.006),
}
