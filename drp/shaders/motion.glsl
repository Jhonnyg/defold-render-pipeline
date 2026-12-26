// TAA and motion blur sample the same hardware depth and model velocity.
// The model pass stores positive view depth in half precision.
float drp_motion_depth(vec4 projection, float z)
{
    return min(65000.0, abs((projection.y - z * projection.w) / (projection.x - z * projection.z)));
}

bool drp_motion_matches(vec4 velocity, float depth)
{
    return velocity.a > 0.0 && abs(velocity.a - depth) <= max(depth * 0.005, 0.001);
}

vec4 drp_previous_clip(mat4 reprojection, vec2 uv, vec2 jitter, float z)
{
    return reprojection * vec4((uv - jitter) * 2.0 - 1.0, z, 1.0);
}
