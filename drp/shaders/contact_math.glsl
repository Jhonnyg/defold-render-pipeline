#ifndef DRP_CONTACT_MATH_GLSL
#define DRP_CONTACT_MATH_GLSL

// Homogeneous interpolation for a known projected travel distance.
// Remain inside the requested world segment and sample every pixel if
// the major axis would otherwise span more pixels than the tap budget.
float drp_contact_parameter(float origin_w, float delta_w, float span, float fraction, float steps)
{
    float end_w = max(origin_w + delta_w, 0.00001);
    float denominator = max(end_w, span / steps) - fraction * delta_w;
    return min(1.0, fraction * origin_w / max(denominator, 0.00001));
}

#endif
