// Store three UNORM channels and a shared scale. Round the peak up to
// the next representable scale (five exponent bits, three mantissa bits).
// The capture is nearest-sampled. Filter in linear light after decoding.
// 1/65536 has biased exponent 111. Eight scale steps per exponent
// give codes 888..1143, ending at 61440, just below the FP16 limit.
const uint GI_MIN_SCALE = 111u * 8u;
vec4 gi_pack_hdr(vec3 color)
{
    float peak = max(color.r,max(color.g,color.b));
    uint scale = (floatBitsToUint(clamp(peak,exp2(-16.0),61440.0))+0xfffffu)>>20u;
    return vec4(color/uintBitsToFloat(scale<<20u),float(scale-GI_MIN_SCALE)/255.0);
}

vec3 gi_unpack_hdr(vec4 bytes)
{
    uint scale = GI_MIN_SCALE+uint(bytes.a*255.0+0.5);
    return bytes.rgb*uintBitsToFloat(scale<<20u);
}

// Keep the full three-component normal at unoccluded receivers. Reserve
// the outer half of the unit ball for visibility, so even fully occluded
// normals retain enough precision for the isolated reflection view.
vec4 gi_pack_normal(vec3 n, float roughness, float visibility)
{
    return vec4(n*(0.25+0.25*visibility)+0.5, min(2.0*roughness,1.0));
}

// A nearest-sampled RGBA16F texel carries the original four HDR bytes
// and 24 bits of receiver reflectance. Put 14 bits into each half using
// exponents 1..16 and the full mantissa. No NaNs, denormals or sign bits.
const uvec4 GI_RESPONSE_SHIFT = uvec4(0,6,12,18);
vec4 gi_pack_probe(vec3 radiance, vec3 response)
{
    uvec4 hdr = uvec4(clamp(gi_pack_hdr(radiance),0.0,1.0)*255.0+0.5);
    uint rgb = packUnorm4x8(vec4(sqrt(response),0.0));
    uvec4 bits = hdr | (((uvec4(rgb) >> GI_RESPONSE_SHIFT) & 63u) << 8u);
    return uintBitsToFloat((113u << 23u) + (bits << 13u));
}

vec3 gi_unpack_probe(vec4 value, out vec3 response)
{
    uvec4 bits = (floatBitsToUint(value) - (113u << 23u)) >> 13u;
    uvec4 parts = (bits >> 8u) << GI_RESPONSE_SHIFT;
    vec3 root = unpackUnorm4x8(parts.x | parts.y | parts.z | parts.w).rgb;
    response = root*root;
    return gi_unpack_hdr(vec4(bits & 255u)/255.0);
}
