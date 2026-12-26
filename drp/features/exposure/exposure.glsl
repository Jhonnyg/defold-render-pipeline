// The meter stores the weighted mean in log2 space. Bound both extremes
// before taking logs so black and half-float highlights always yield finite EV.
float drp_log_luminance(vec3 color)
{
    vec3 rgb = clamp(color, vec3(0.0), vec3(65000.0));
    float luminance = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    return luminance > 1.0 / 65536.0 ? log2(luminance) : -16.0;
}

float drp_target_ev(float weightedLog, float weight, float minEV, float maxEV)
{
    return clamp(log2(0.18) - weightedLog / max(weight, 0.00001), minEV, maxEV);
}

float drp_adapt_ev(float previous, float target, float brighten, float darken)
{
    float fraction = target > previous ? brighten : darken;
    if (fraction >= 1.0) return target;
    return previous + (target - previous) * fraction;
}

// Store a coarse EV plus a small signed residual in RG. Rounding a single
// half float every frame can stall slow adaptation well short of the target.
float drp_coarse_ev(float ev)
{
    return floor(ev * 32.0 + 0.5) / 32.0;
}
