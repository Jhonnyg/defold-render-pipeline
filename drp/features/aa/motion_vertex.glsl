#ifdef PBR_SKINNED
uniform sampler2D pose_matrix_cache_previous;
#endif

uniform vs_motion {
    mat4 mtx_world_previous;
    mat4 motion_previous_view;
    mat4 motion_projection;
    vec4 model_history_valid;
#ifdef PBR_SKINNED
    vec4 animation_data_previous;
#endif
};

out vec4 motion_current;
out vec4 motion_previous;
out vec2 motion_depth;

#ifdef PBR_SKINNED
// Defold packs three columns per bone, with translation in their W components.
// Offsets and atlas dimensions can change as other actors enter the scene.
vec3 previousBone(int index, vec3 p) {
    int first = int(animation_data_previous.x) + 3 * index;
    vec2 size = animation_data_previous.zw;
    vec4 x = texture(pose_matrix_cache_previous, get_bone_uv(size, first));
    vec4 y = texture(pose_matrix_cache_previous, get_bone_uv(size, first + 1));
    vec4 z = texture(pose_matrix_cache_previous, get_bone_uv(size, first + 2));
    return mat3(x.xyz, y.xyz, z.xyz) * p + vec3(x.w, y.w, z.w);
}
#endif

void main() {
    vec4 local = vec4(position.xyz, 1.0);
    vec4 previous = local;
#ifdef PBR_SKINNED
    local = get_skinned_position(local);
    if (animation_data_previous.y > 0.0) {
        previous.xyz = previousBone(int(bone_indices.x), position.xyz) * bone_weights.x
                     + previousBone(int(bone_indices.y), position.xyz) * bone_weights.y
                     + previousBone(int(bone_indices.z), position.xyz) * bone_weights.z
                     + previousBone(int(bone_indices.w), position.xyz) * bone_weights.w;
    }
#endif
    var_color = color;
    var_texcoord0 = texcoord0;
    var_position = mtx_worldview * local;
    vec4 old = motion_previous_view * (mtx_world_previous * previous);
    // Rasterize with the scene jitter. Both velocity endpoints use the same
    // stable projection. Interpolate homogeneous coordinates before dividing.
    gl_Position = mtx_proj * var_position;
    motion_current = motion_projection * var_position;
    motion_previous = motion_projection * old;
    motion_depth = vec2(-var_position.z, -old.z * model_history_valid.x);
}
