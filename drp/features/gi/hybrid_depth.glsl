// Use the original hardware depth for both the trace and the transparent
// pass. Defold exposes the camera projection in OpenGL clip coordinates.
uniform GiHybrid { mat4 drp_ao_projection; };
uniform sampler2D gi_z;

float gi_view_depth(float depth)
{
    if (depth >= 1.0) return 0.0;
    float z = depth*2.0-1.0;
    return (drp_ao_projection[3][2]-z*drp_ao_projection[3][3]) /
           (drp_ao_projection[2][2]-z*drp_ao_projection[2][3]);
}

float gi_view_depth_at(vec2 uv)
{
    return gi_view_depth(textureLod(gi_z,uv,0.0).r);
}
