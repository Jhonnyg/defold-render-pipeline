#include "/drp/shaders/gltf_surface.glsl"
in vec4 motion_current;
in vec4 motion_previous;
in vec2 motion_depth;
out vec4 out_fragColor;

void main() {
    PBRMaterial inputs = drp_sample_material(MOTION_ALPHA);
    if (drp_should_discard(inputs)) discard;

    // RG = current minus previous UV. Zero A means uncovered and
    // negative B means no valid motion for this fragment.
    float depth = min(motion_depth.x, 65000.0);
    float previousDepthOrOpacity = min(motion_depth.y, 65000.0);
#ifdef MOTION_TRANSPARENT
    // Keep the underlying velocity where the background contributes more.
    // Negative A distinguishes blended fragments from opaque depth matches.
    if (inputs.baseColor.a < 0.5) discard;
    depth = -depth;
    previousDepthOrOpacity = inputs.baseColor.a;
#endif
    if (motion_depth.y <= 0.0 || motion_previous.w <= 0.0 || abs(motion_previous.z) > motion_previous.w) {
        out_fragColor = vec4(0.0, 0.0, -1.0, depth);
        return;
    }
    vec2 delta = motion_current.xy / motion_current.w - motion_previous.xy / motion_previous.w;
    out_fragColor = vec4(clamp(0.5 * delta, -2.0, 2.0), previousDepthOrOpacity, depth);
}
