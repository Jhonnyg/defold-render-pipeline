// Shared-exponent RGB leaves one word for the projected view direction.
const float GI_SMOOTH = 0.40;
const float GI_ROUGH = 0.84;
const float GI_MID = 0.60;
vec3 gi_decode_rgb(float word)
{
    uint v = floatBitsToUint(word);
    uvec3 m = uvec3(v,v>>9u,v>>18u)&511u;
    return vec3(m)*exp2(float(v>>27u)-24.0);
}
