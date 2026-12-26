// Positive radii are behind the focus plane. Evaluate relative to the far
// plane to preserve precision when the near / far ratio is very small.
float dofRadius(float depth)
{
    return clamp(dof_lens.x - (1.0 - depth) * dof_lens.y, dof_lens.z, dof_lens.w);
}

// Address non-overlapping 2x2 footprints even on odd-sized viewports.
ivec2 dofOrigin(vec2 uv, ivec2 size)
{
    return ivec2(uv * vec2((size + 1) / 2)) * 2;
}

float dofCoverage(float radius)
{
    return smoothstep(0.5, 2.0, radius);
}
