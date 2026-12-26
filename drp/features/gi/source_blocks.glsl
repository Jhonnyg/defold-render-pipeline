// Both source passes reduce the same aligned blocks for long groups.
// Tail lanes contribute zero and must still participate in every barrier.
shared vec4 sums[128];
void gi_source_block(vec4 value)
{
    uint lane = gl_LocalInvocationID.x;
    sums[lane] = value;
    barrier();
    for (uint stride=64u;stride>0u;stride/=2u) {
        if (lane < stride) sums[lane] += sums[lane+stride];
        barrier();
    }
    if (lane==0u) light_data[graph[1]+gl_WorkGroupID.x] = sums[0];
}
