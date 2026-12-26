// Positive radii are behind the focus plane. Evaluate relative to the far
// plane to preserve precision when the near / far ratio is very small.
float dofRadius(float depth)
{
    return clamp(dof_lens.x - (1.0 - depth) * dof_lens.y, dof_lens.z, dof_lens.w);
}

// Address non-overlapping footprints even on odd-sized viewports.
ivec2 dofOrigin(vec2 uv, ivec2 size, int stride)
{
    return ivec2(uv * vec2((size + stride - 1) / stride)) * stride;
}

float dofCoverage(float radius)
{
    return smoothstep(0.5, 2.0, radius);
}
