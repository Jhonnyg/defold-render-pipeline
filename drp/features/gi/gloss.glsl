// Shared-exponent RGB leaves one word for the projected view direction.
const float GI_SMOOTH = 0.40;
const float GI_ROUGH = 0.84;
const float GI_MID = 0.60;
float gi_encode_rgb(vec3 c)
{
    float peak = max(c.r,max(c.g,c.b));
    int e = clamp(int(floor(log2(max(peak,exp2(-16.0)))))+16,0,31);
    uvec3 m = uvec3(clamp(c*exp2(float(24-e))+0.5,0.0,511.0));
    return uintBitsToFloat(m.x | (m.y << 9u) | (m.z << 18u) | (uint(e) << 27u));
}

vec3 gi_decode_rgb(float word)
{
    uint v = floatBitsToUint(word);
    uvec3 m = uvec3(v,v>>9u,v>>18u)&511u;
    return vec3(m)*exp2(float(v>>27u)-24.0);
}
