vec3 drp_view_position(mat4 inverse_projection, vec2 uv, float depth)
{
    // Solve homogeneous unprojection for a known view-space Z. Unlike a
    // symmetric-frustum shortcut, this also handles off-center and orthographic
    // cameras and does not depend on the hardware depth range.
    vec4 origin = inverse_projection * vec4(uv * 2.0 - 1.0, 0.0, 1.0);
    vec4 axis = inverse_projection[2];
    // Cancel the clip-Z denominator algebraically before dividing. Computing
    // clip Z first would lose precision as perspective depth approaches far Z.
    float depth_axis = axis.z + depth * axis.w;
    float clip_offset = -depth * origin.w - origin.z;
    vec4 position = origin * depth_axis + axis * clip_offset;
    float divisor = origin.w * axis.z - origin.z * axis.w;
    return vec3(position.x / divisor, position.y / divisor, -depth);
}
