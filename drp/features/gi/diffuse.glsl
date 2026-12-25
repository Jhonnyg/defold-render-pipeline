// Both diffuse paths must use the same link order, reduction tree and
// fixed lighting term as the view-dependent gather.
shared vec3 partial[32];

vec3 gi_diffuse_gather(uint site, bool gather)
{
    uint lane = gl_LocalInvocationID.x;
    vec3 sum = vec3(0.0);
    uint linkCount = gather ? 128u : 0u;
    for (uint k = lane; k < linkCount; k += 32u) {
        uint index = site * 128u + k;
        uint link = graph[graph[6]+index];
        uint high = bitfieldExtract(graph[graph[11] + index/8u], int(index%8u)*4, 4);
        uint group = (link & 65535u) | (high << 16u);
        if (group < graph[2])
            sum += unpackHalf2x16(link).y * light_data[transfer_group_base()+group].rgb;
    }
    partial[lane] = sum;
    barrier();
    for (uint stride = 16u; stride > 0u; stride /= 2u) {
        if (lane < stride) partial[lane] += partial[lane+stride];
        barrier();
    }
    return gather ? partial[0] + gi_mix(site, 1u, gi_gains.xyz) : vec3(0);
}
