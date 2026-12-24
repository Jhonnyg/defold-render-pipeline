// The bake drew cosine-weighted rays. Each link already integrates
// N.L / pi, so replacing Lambert by GGX requires multiplying by pi * BRDF.
float kernel(float nh, float nl, float nv, float r)
{
    float alpha = r*r;
    return pbr_evaluate_distribution_ggx(nh,alpha) * pbr_evaluate_visibility_ggx(nl,nv,alpha);
}

// DGI5 carries the receiver-to-hit direction. Decode both hemispheres,
// including the seam at the negative Z pole.
vec3 link_direction(uint index)
{
    uint word = graph[graph[3] + index/2u] >> ((index & 1u)*16u);
    vec2 p = vec2(uvec2(word,word >> 8u) & 255u) * (2.0/255.0) - 1.0;
    vec3 n = vec3(p,1.0-abs(p.x)-abs(p.y));
    float fold = max(-n.z,0.0);
    n.xy -= sign(n.xy)*fold;
    return normalize(n);
}


// The filter reuses the full precision centers. Save a subcell offset in
// the unused alpha of fixed direct light for the later curve vertex pass.
vec3 gi_cell(uint id, out float scale)
{
    uint row = surface_record(id);
    uint xy = graph[row];
    scale = uintBitsToFloat((xy & 8192u) == 0u ? graph[graph[28]+3u] : graph[8]);
    return vec3(xy & 8191u, xy >> 14u, graph[row+1u]);
}

vec3 gi_origin()
{
    uint start = graph[28];
    return uintBitsToFloat(uvec3(graph[start],graph[start+1u],graph[start+2u]));
}

float gi_pack_center(uint id, vec3 p)
{
    float scale;
    vec3 cell = gi_cell(id,scale);
    uvec3 q = uvec3(clamp((p-gi_origin())*scale-cell,0.0,1.0)*1023.0+0.5);
    return uintBitsToFloat(q.x | (q.y<<10u) | (q.z<<20u));
}
