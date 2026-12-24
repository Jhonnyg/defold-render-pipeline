in highp vec4 gi_curve0;
in highp vec4 gi_curve1;
in highp vec4 gi_curve2;
in highp vec4 gi_curve3;
in highp vec4 gi_curve4;
in highp vec4 gi_curve5;
in highp vec4 gi_curve6;
in highp vec4 gi_curve7;
in highp vec4 gi_curve8;
in highp vec4 gi_curve9;
in highp vec4 gi_curve10;
in highp vec4 gi_curve11;
// Preserve hue and bound the local linear approximation where normals
// change rapidly. On the smooth mesh the gradient follows the pixel normal.
vec3 gi_correct(vec3 rgb, vec4 slope, vec3 n)
{
    float y = dot(rgb,vec3(0.2126,0.7152,0.0722));
    float delta = dot(slope,vec4(n,1.0));
    return rgb * clamp(1.0+delta/max(1e-7,y),0.5,1.5);
}

// A compact GGX lobe per occupied octant. The length of the normalized
// first moment measures concentration. Broaden the lobe for diffuse bins.
vec3 gi_lobe(vec3 energy, vec3 moment, vec3 n, vec3 v, float nv, float a2)
{
    float power = dot(energy,vec3(0.2126,0.7152,0.0722));
    float len = length(moment);
    if (len < 1e-8 || power <= 0.0) return vec3(0.0);
    vec3 l = moment/len;
    float nl = dot(n,l);
    if (nl <= 0.0) return vec3(0.0);
    vec3 h = normalize(l+v);
    float alpha = sqrt(a2+0.45*max(0.0,1.0-len/power));
    float f = pbr_evaluate_fresnel_schlick(vec3(0.04),vec3(1.0),dot(v,h)).x;
    float d = pbr_evaluate_distribution_ggx(clamp(dot(n,h),0.0,1.0),alpha);
    return energy * (PBR_PI*f*d*pbr_evaluate_visibility_ggx(nl,nv,alpha));
}

vec3 gi_lobes(vec3 n, vec3 v, float roughness)
{
    float nv = max(0.03,dot(n,v));
    float a = clamp(roughness,GI_SMOOTH,GI_ROUGH);
    float a2 = a*a*a*a;
    vec3 sum = vec3(0.0);
    sum += gi_lobe(gi_curve0.xyz,vec3(gi_curve0.w,gi_curve1.xy),n,v,nv,a2);
    sum += gi_lobe(vec3(gi_curve1.zw,gi_curve2.x),gi_curve2.yzw,n,v,nv,a2);
    sum += gi_lobe(gi_curve3.xyz,vec3(gi_curve3.w,gi_curve4.xy),n,v,nv,a2);
    sum += gi_lobe(vec3(gi_curve4.zw,gi_curve5.x),gi_curve5.yzw,n,v,nv,a2);
    sum += gi_lobe(gi_curve6.xyz,vec3(gi_curve6.w,gi_curve7.xy),n,v,nv,a2);
    sum += gi_lobe(vec3(gi_curve7.zw,gi_curve8.x),gi_curve8.yzw,n,v,nv,a2);
    sum += gi_lobe(gi_curve9.xyz,vec3(gi_curve9.w,gi_curve10.xy),n,v,nv,a2);
    sum += gi_lobe(vec3(gi_curve10.zw,gi_curve11.x),gi_curve11.yzw,n,v,nv,a2);
    return sum;
}
