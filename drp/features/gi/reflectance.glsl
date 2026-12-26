// Integrated GGX single scattering under uniform incident light. Schlick
// Fresnel is affine in F0, so two scalar integrals cover all RGB materials.
// Fitted to the same correlated Smith integrand as tools/reflections/bake.py.
// See tools/reflections/fit_response.py for the fit and its error bounds.
vec2 gi_environment_brdf(float nv, float roughness)
{
    float x = sqrt(clamp(nv,0.0,1.0));
    float r = clamp(roughness,0.04,1.0);
    // Evaluate the unit-reflector and black-F0 fits together. The former
    // varies with GGX alpha and the latter with perceptual roughness.
    vec2 y = vec2(r*r,r);
    vec2 p = vec2(0.93949550,0.91471741)
        + x*(vec2(-4.44609858,-2.87442601) + x*(vec2(6.30886121,2.99893415) + x*vec2(-2.23267863,-1.03873661)))
        + y*(vec2(-0.86975746,-0.10309681) + x*(vec2(2.47097852,0.26571630) + x*vec2(-1.84778127,-0.16514369))
        + y*(vec2(2.12082360,-0.02281913) + x*vec2(-1.35544825,0.02486505) + y*vec2(-0.59560626,-0.00045667)));
    vec2 q = vec2(1.0)
        + x*(vec2(-4.77318755,-3.19461649) + x*(vec2(6.87585802,5.73098192) + x*vec2(-2.54427994,-3.31917998)))
        + y*(vec2(-0.65028473,0.74636137) + x*(vec2(1.79031644,-5.61155895) + x*vec2(-1.35540538,7.43125032))
        + y*(vec2(1.49967737,7.89795715) + x*vec2(0.13677476,-15.97471570) + y*vec2(-0.19772258,6.39709217)));
    vec2 endpoints = clamp(p/q,0.0,1.0);
    float bias = min(endpoints.y,endpoints.x);
    return vec2(endpoints.x-bias,bias);
}
